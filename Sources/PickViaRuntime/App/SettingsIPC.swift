import Darwin
import Foundation
import Observation
import PickViaCore

private let ignorePipeSignal: Void = {
  _ = signal(SIGPIPE, SIG_IGN)
}()

package enum SettingsHostCommand: Codable, Equatable, Sendable {
  case open(
    destination: SettingsDestination,
    contextualChooser: Bool,
    configurationRecovery: ConfigurationRecoveryState = .none
  )
  case openWelcome
  case loginItemStatus(LoginItemStatus, errorMessage: String? = nil)
  case automaticUpdateChecks(Bool)
  case profileFolderChangeResult(success: Bool)
  case reloadConfig
  case reloadPolicies
  case terminate
}

package enum SettingsHelperEvent: Codable, Equatable, Sendable {
  case ready
  case configChanged(deniedBrowserIDs: Set<String>)
  case profileFolderChanged(id: String, transfer: Data?)
  case policiesChanged
  case preferencesChanged
  case previewChooser(RouteKind)
  case setLoginItem(enabled: Bool)
  case refreshLoginItemStatus
  case openLoginItems
  case checkForUpdates
  case setAutomaticUpdateChecks(Bool)
  case settingsClosed
  case quitApp
}

package extension LoginItemStatus {
  init?(rawLoginStatus: String) {
    self.init(rawValue: rawLoginStatus)
  }
}

package enum SettingsIPCLineCodec {
  package static func encodeLine<T: Encodable>(_ value: T) throws -> Data {
    var data = try JSONEncoder().encode(value)
    data.append(0x0A)
    return data
  }

  package static func drainJSONLines<T: Decodable>(
    from buffer: inout Data,
    flushRemainder: Bool = false
  ) -> [T] {
    var decoded: [T] = []
    let decoder = JSONDecoder()
    while let newline = buffer.firstIndex(of: 0x0A) {
      let line = buffer[..<newline]
      buffer.removeSubrange(...newline)
      guard !line.isEmpty else { continue }
      if let message = try? decoder.decode(T.self, from: Data(line)) {
        decoded.append(message)
      }
    }
    if flushRemainder, !buffer.isEmpty {
      let remainder = buffer
      buffer.removeAll(keepingCapacity: false)
      if let message = try? decoder.decode(T.self, from: remainder) {
        decoded.append(message)
      }
    }
    return decoded
  }
}

@MainActor
package protocol SettingsHelperProcessHandle: AnyObject {
  var isRunning: Bool { get }
  var processIdentifier: Int32? { get }
  func send(_ command: SettingsHostCommand)
  func terminate()
}

extension SettingsHelperProcessHandle {
  package var processIdentifier: Int32? { nil }
}

package struct SettingsHelperLaunchRequest: Sendable {
  package enum Mode: Sendable, Equatable {
    case interactive(SettingsHostCommand)
    case e2eDriver(String)
  }

  package let executableURL: URL
  package let mode: Mode
  package let loginItemStatus: LoginItemStatus

  package init(executableURL: URL, mode: Mode, loginItemStatus: LoginItemStatus) {
    self.executableURL = executableURL
    self.mode = mode
    self.loginItemStatus = loginItemStatus
  }

  package var arguments: [String] {
    switch mode {
    case .interactive(let command):
      var args = ["--ipc-stdio", "--login-item-status", loginItemStatus.rawValue]
      switch command {
      case .open(
        let destination,
        let contextualChooser,
        let configurationRecovery
      ):
        args.append(contentsOf: ["--open", destination.rawValue])
        if contextualChooser { args.append("--contextual-chooser") }
        if configurationRecovery != .none {
          args.append(contentsOf: ["--recovery", configurationRecovery.rawValue])
        }
      case .openWelcome:
        args.append("--welcome")
      case .loginItemStatus, .automaticUpdateChecks, .profileFolderChangeResult, .reloadConfig, .reloadPolicies, .terminate:
        break
      }
      return args
    case .e2eDriver(let name):
      return ["--e2e-driver", name]
    }
  }
}

private final class IPCStdoutReader: @unchecked Sendable {
  private let stdoutHandle: FileHandle
  private let onEvent: @MainActor @Sendable (SettingsHelperEvent) -> Void
  private let ioQueue = DispatchQueue(label: "dev.bozhenpeng.PickVia.SettingsIPC.stdout")
  private var readBuffer = Data()
  private var finished = false

  init(
    stdoutHandle: FileHandle,
    onEvent: @escaping @MainActor @Sendable (SettingsHelperEvent) -> Void
  ) {
    self.stdoutHandle = stdoutHandle
    self.onEvent = onEvent
    stdoutHandle.readabilityHandler = { [weak self] handle in
      self?.handleReadable(handle)
    }
  }

  deinit {
    stdoutHandle.readabilityHandler = nil
  }

  private func handleReadable(_ handle: FileHandle) {
    ioQueue.sync {
      guard !finished else { return }
      let chunk = handle.availableData
      if chunk.isEmpty {
        handle.readabilityHandler = nil
        return
      }
      consumeLocked(chunk: chunk, flushRemainder: false)
    }
  }

  func consumeRemainderAndClose() {
    stdoutHandle.readabilityHandler = nil
    ioQueue.sync {
      guard !finished else { return }
      let remainder = (try? stdoutHandle.readToEnd()) ?? Data()
      consumeLocked(chunk: remainder, flushRemainder: true)
      try? stdoutHandle.close()
    }
  }

  func cancelAndClose() {
    stdoutHandle.readabilityHandler = nil
    ioQueue.sync {
      guard !finished else { return }
      finished = true
      readBuffer.removeAll(keepingCapacity: false)
      try? stdoutHandle.close()
    }
  }

  private func consumeLocked(chunk: Data, flushRemainder: Bool) {
    if !chunk.isEmpty {
      readBuffer.append(chunk)
    }
    let events: [SettingsHelperEvent] = SettingsIPCLineCodec.drainJSONLines(
      from: &readBuffer, flushRemainder: flushRemainder)
    if flushRemainder {
      finished = true
    }
    guard !events.isEmpty else { return }
    let deliver = onEvent
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        for event in events {
          deliver(event)
        }
      }
    }
  }
}

@MainActor
package final class FoundationSettingsHelperProcess: SettingsHelperProcessHandle {
  private let process: Process
  private let stdinHandle: FileHandle
  private let reader: IPCStdoutReader

  package var isRunning: Bool { process.isRunning }
  package var processIdentifier: Int32? { process.isRunning ? process.processIdentifier : nil }

  package init(
    request: SettingsHelperLaunchRequest,
    onEvent: @escaping @MainActor @Sendable (SettingsHelperEvent) -> Void,
    onTerminated: @escaping @MainActor @Sendable () -> Void
  ) throws {
    _ = ignorePipeSignal
    let process = Process()
    let stdinPipe = Pipe()
    let stdoutPipe = Pipe()
    process.executableURL = request.executableURL
    process.arguments = request.arguments
    process.standardInput = stdinPipe
    process.standardOutput = stdoutPipe

    let stdinHandle = stdinPipe.fileHandleForWriting
    let reader = IPCStdoutReader(stdoutHandle: stdoutPipe.fileHandleForReading, onEvent: onEvent)
    self.process = process
    self.stdinHandle = stdinHandle
    self.reader = reader

    process.terminationHandler = { _ in
      reader.consumeRemainderAndClose()
      try? stdinHandle.close()
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          onTerminated()
        }
      }
    }

    do {
      try process.run()
    } catch {
      process.terminationHandler = nil
      reader.cancelAndClose()
      try? stdoutPipe.fileHandleForWriting.close()
      try? stdinPipe.fileHandleForReading.close()
      try? stdinHandle.close()
      throw error
    }
  }

  package func send(_ command: SettingsHostCommand) {
    _ = ignorePipeSignal
    guard process.isRunning,
      let data = try? SettingsIPCLineCodec.encodeLine(command)
    else { return }
    do {
      try stdinHandle.write(contentsOf: data)
    } catch {
      // End the helper session if it cannot receive the reply it is waiting for.
      if case .profileFolderChangeResult = command { try? stdinHandle.close() }
    }
  }

  package func terminate() {
    if process.isRunning {
      send(.terminate)
      process.terminate()
    }
  }
}

@MainActor
@Observable
package final class SettingsProcessCoordinator {
  package typealias Spawner = @MainActor (
    SettingsHelperLaunchRequest,
    @escaping @MainActor @Sendable (SettingsHelperEvent) -> Void,
    @escaping @MainActor @Sendable () -> Void
  ) throws -> any SettingsHelperProcessHandle

  package private(set) var isRunning = false
  package var activeProcessIdentifier: Int32? {
    activeHandle?.isRunning == true ? activeHandle?.processIdentifier : nil
  }
  @ObservationIgnored package var onEvent: (@MainActor (SettingsHelperEvent) -> Void)?
  @ObservationIgnored package var onTerminated: (@MainActor () -> Void)?

  @ObservationIgnored private let executableURL: () -> URL
  @ObservationIgnored private let loginItemStatusProvider: @MainActor () -> LoginItemStatus
  @ObservationIgnored private let spawner: Spawner
  @ObservationIgnored private var activeHandle: (any SettingsHelperProcessHandle)?
  @ObservationIgnored private var activeGeneration = 0

  package init(
    executableURL: @escaping () -> URL = { defaultExecutableURL() },
    loginItemStatusProvider: @escaping @MainActor () -> LoginItemStatus = { .off },
    spawner: @escaping Spawner = { request, onEvent, onTerminated in
      try FoundationSettingsHelperProcess(
        request: request, onEvent: onEvent, onTerminated: onTerminated)
    }
  ) {
    self.executableURL = executableURL
    self.loginItemStatusProvider = loginItemStatusProvider
    self.spawner = spawner
  }

  package static func defaultExecutableURL(bundle: Bundle = .main) -> URL {
    bundle.bundleURL.appending(path: "Contents/MacOS/PickViaSettings")
  }

  package func open(
    destination: SettingsDestination,
    contextualChooser: Bool,
    configurationRecovery: ConfigurationRecoveryState = .none
  ) {
    let command = SettingsHostCommand.open(
      destination: destination,
      contextualChooser: contextualChooser,
      configurationRecovery: configurationRecovery
    )
    if let activeHandle, activeHandle.isRunning {
      activeHandle.send(command)
      return
    }
    launch(.interactive(command))
  }

  package func openWelcome() {
    let command = SettingsHostCommand.openWelcome
    if let activeHandle, activeHandle.isRunning {
      activeHandle.send(command)
      return
    }
    launch(.interactive(command))
  }

  package func launchE2EDriver(_ driverName: String) {
    if let activeHandle, activeHandle.isRunning {
      return
    }
    launch(.e2eDriver(driverName))
  }

  package func sendLoginItemStatus(_ status: LoginItemStatus, errorMessage: String? = nil) {
    guard let activeHandle, activeHandle.isRunning else { return }
    activeHandle.send(.loginItemStatus(status, errorMessage: errorMessage))
  }

  package func sendProfileFolderChangeResult(success: Bool) {
    activeHandle?.send(.profileFolderChangeResult(success: success))
  }

  package func sendAutomaticUpdateChecks(_ enabled: Bool) {
    guard let activeHandle, activeHandle.isRunning else { return }
    activeHandle.send(.automaticUpdateChecks(enabled))
  }

  package func sendReloadConfig() {
    guard let activeHandle, activeHandle.isRunning else { return }
    activeHandle.send(.reloadConfig)
  }

  package func sendReloadPolicies() {
    guard let activeHandle, activeHandle.isRunning else { return }
    activeHandle.send(.reloadPolicies)
  }

  package func terminateIfRunning() {
    activeGeneration &+= 1
    activeHandle?.terminate()
    activeHandle = nil
    isRunning = false
  }

  private func launch(_ mode: SettingsHelperLaunchRequest.Mode) {
    let request = SettingsHelperLaunchRequest(
      executableURL: executableURL(),
      mode: mode,
      loginItemStatus: loginItemStatusProvider()
    )
    activeGeneration &+= 1
    let generation = activeGeneration
    do {
      let handle = try spawner(
        request,
        { [weak self] event in
          guard let self, self.activeGeneration == generation else { return }
          self.onEvent?(event)
        },
        { [weak self] in
          guard let self, self.activeGeneration == generation else { return }
          self.activeHandle = nil
          self.isRunning = false
          self.onTerminated?()
        }
      )
      activeHandle = handle
      isRunning = true
    } catch {
      activeHandle = nil
      isRunning = false
      onTerminated?()
    }
  }
}
