#if PICKVIA_E2E_AUTOMATION
  import Darwin
  import Foundation
  import PickViaCore

  enum E2ELaunchProvenanceOutcome: String, Codable, Equatable {
    case launchObserved = "launch-observed"
    case launchUnproven = "launch-unproven"
    case launchError = "launch-error"
  }

  enum E2ELaunchProvenanceMechanism: String, CaseIterable, Codable, Equatable {
    case process
    case workspace
    case duckduckgo
    case safariAccessibility = "safari-accessibility"

    init(_ mechanism: BrowserLaunchMechanism) {
      switch mechanism {
      case .process: self = .process
      case .workspace: self = .workspace
      case .duckDuckGo: self = .duckduckgo
      case .safariAccessibility: self = .safariAccessibility
      }
    }
  }

  struct E2ELaunchProvenanceRecord: Codable, Equatable {
    let session: String
    let request: String
    let target: String
    let bundleIdentifier: String
    let mode: String
    let mechanism: String
    let processIdentifier: Int32?
    let outcome: E2ELaunchProvenanceOutcome

    func encodedLine() throws -> Data {
      guard E2ENonce.isValid(session), E2ENonce.isValid(request) else {
        throw ValidationError.invalidNonce
      }
      guard
        Self.isSafeTarget(target, maximumBytes: 512),
        !target.contains("://"),
        Self.isSafeBundleIdentifier(bundleIdentifier),
        BrowserMode(rawValue: mode) != nil,
        E2ELaunchProvenanceMechanism(rawValue: mechanism) != nil
      else { throw ValidationError.invalidField }
      switch outcome {
      case .launchObserved:
        guard let processIdentifier, processIdentifier > 0 else {
          throw ValidationError.inconsistentOutcome
        }
      case .launchUnproven, .launchError:
        guard processIdentifier == nil else {
          throw ValidationError.inconsistentOutcome
        }
      }

      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      var data = try encoder.encode(self)
      data.append(0x0A)
      guard data.count <= E2ELaunchProvenanceWriter.maximumRecordBytes else {
        throw ValidationError.recordTooLarge
      }
      return data
    }

    private static func isSafeTarget(_ value: String, maximumBytes: Int) -> Bool {
      guard
        !value.isEmpty,
        value.utf8.count <= maximumBytes,
        value == value.trimmingCharacters(in: .whitespacesAndNewlines)
      else { return false }
      return !value.unicodeScalars.contains { scalar in
        CharacterSet.controlCharacters.contains(scalar)
      }
    }

    private static func isSafeBundleIdentifier(_ value: String) -> Bool {
      guard !value.isEmpty, value.utf8.count <= 255 else { return false }
      return value.utf8.allSatisfy { byte in
        switch byte {
        case 45, 46, 48...57, 65...90, 95, 97...122:
          true
        default:
          false
        }
      }
    }

    enum ValidationError: Error {
      case invalidNonce
      case invalidField
      case inconsistentOutcome
      case recordTooLarge
    }
  }

  package final class E2ELaunchProvenanceWriter:
    BrowserLaunchProvenanceSinking, @unchecked Sendable
  {
    package static let maximumRecordBytes = 512

    private let fifo: URL
    private let currentUID: uid_t
    private let lock = NSLock()
    private var attemptedRequests: Set<String> = []

    package init(
      fifo: URL,
      currentUID: uid_t = getuid()
    ) {
      self.fifo = fifo
      self.currentUID = currentUID
    }

    package func record(
      _ event: BrowserLaunchProvenanceEvent,
      context: BrowserLaunchProvenanceContext
    ) -> Bool {
      let mechanism: BrowserLaunchMechanism
      let outcome: E2ELaunchProvenanceOutcome
      let processIdentifier: Int32?
      switch event {
      case .observed(let observation):
        mechanism = observation.mechanism
        outcome = .launchObserved
        processIdentifier = observation.processIdentifier
      case .launchUnproven(let value):
        mechanism = value
        outcome = .launchUnproven
        processIdentifier = nil
      case .launchError(let value):
        mechanism = value
        outcome = .launchError
        processIdentifier = nil
      }
      return write(
        E2ELaunchProvenanceRecord(
          session: context.sessionNonce,
          request: context.requestNonce,
          target: context.targetID,
          bundleIdentifier: context.expectedBundleIdentifier,
          mode: context.mode.rawValue,
          mechanism: E2ELaunchProvenanceMechanism(mechanism).rawValue,
          processIdentifier: processIdentifier,
          outcome: outcome
        )
      )
    }

    func write(_ record: E2ELaunchProvenanceRecord) -> Bool {
      lock.lock()
      guard attemptedRequests.insert(record.request).inserted else {
        lock.unlock()
        return false
      }
      lock.unlock()

      guard let line = try? record.encodedLine() else { return false }
      return E2EFIFOWriter.write(line, to: fifo, currentUID: currentUID)
    }
  }
#endif
