import AppKit
import Foundation
import Testing
import os

@testable import PickViaCore

struct BrowserLauncherTests {
  let url = URL(string: "https://example.com")!

  func makeTestApplicationBundle(bundleIdentifier: String, version: String? = nil) throws -> URL {
    let application = FileManager.default.temporaryDirectory.appending(
      path: "PickVia-Workspace-\(UUID().uuidString).app",
      directoryHint: .isDirectory
    )
    let contents = application.appending(path: "Contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    var information: [String: Any] = [
      "CFBundleIdentifier": bundleIdentifier,
      "CFBundlePackageType": "APPL",
    ]
    if let version { information["CFBundleShortVersionString"] = version }
    let data = try PropertyListSerialization.data(
      fromPropertyList: information,
      format: .xml,
      options: 0
    )
    try data.write(to: contents.appending(path: "Info.plist"))
    return application
  }

  #if PICKVIA_E2E_AUTOMATION
    enum ChromiumProvenanceCase: CaseIterable {
      case cold, unchanged, changed, initiallyUnverified, acquiredBeforeDispatch, lostBeforeDispatch, wrongColdReceiver
    }

    @Test(arguments: ChromiumProvenanceCase.allCases)
    func namedChromiumProvenanceTracksTheProfileReceiver(test: ChromiumProvenanceCase) async throws {
      let pid = ProcessInfo.processInfo.processIdentifier
      var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
      try #require(proc_pidpath(pid, &path, UInt32(path.count)) > 0)
      let processPath = try #require(path.withUnsafeBufferPointer {
        $0.baseAddress.flatMap { String(validatingCString: $0) }
      })
      let executable = URL(filePath: processPath)
      let dataDirectory = URL(filePath: "/profiles", directoryHint: .isDirectory)
      let binding = ChromiumReceiverBinding(applicationURL: applicationURL,
        bundleIdentifier: "invalid.test.PickViaChromium", root: dataDirectory)
      let validation = BrowserProfileLaunchValidation(
        entries: [.init(url: dataDirectory, kind: .directory, device: 1, inode: 1, owner: 0, mode: 0o700,
          size: 0, modificationSeconds: 0, modificationNanoseconds: 0, changeSeconds: 0, changeNanoseconds: 0)],
        chromiumReceiver: binding)
      let running = ChromiumProfileReceiver.State.running(processIdentifier: pid)
      let observations: [ChromiumProfileReceiver.State?] = switch test {
      case .cold: [.cold, .cold, nil, running, running]
      case .unchanged: [running, running, running, running, running]
      case .changed: [running, running, running, .cold]
      case .initiallyUnverified: [nil]
      case .acquiredBeforeDispatch: [.cold, running]
      case .lostBeforeDispatch: [running, running, nil]
      case .wrongColdReceiver: [.cold, .cold, running, running]
      }
      let responses = OSAllocatedUnfairLock(initialState: observations)
      let sink = RecordingBrowserLaunchProvenanceSink()
      let otherChild = Process()
      defer {
        if otherChild.isRunning {
          otherChild.terminate()
          otherChild.waitUntilExit()
        }
      }
      if test == .wrongColdReceiver {
        otherChild.executableURL = URL(filePath: "/bin/sleep")
        otherChild.arguments = ["5"]
        try otherChild.run()
      }
      let childPID: Int32 = switch test {
      case .cold: pid
      case .wrongColdReceiver: otherChild.processIdentifier
      default: 4_001
      }
      let process = BrowserLauncherTestRecordingProcessRunner(processIdentifier: childPID)
      let launcher = BrowserLauncher(provenanceContext: provenanceContext, provenanceSink: sink,
        trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [:]), processRunner: process,
        workspace: BrowserLauncherTestRecordingWorkspace(), executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
        duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(),
      profileLaunchValidator: BrowserLauncherTestStubProfileLaunchValidator(),
        currentChromiumReceiver: { app, root in
          #expect(app == binding.applicationURL && root == binding.root)
          return responses.withLock { states in states.isEmpty ? nil : states.removeFirst() }
        })
      let arguments = ["--user-data-dir=/profiles", "--profile-directory=Profile 1", url.absoluteString]
      let plan = LaunchPlan.profileExecutable(application: executable, arguments: arguments, validation: validation)
      let event: BrowserLaunchProvenanceEvent
      switch test {
      case .cold, .unchanged:
        let child = try await launcher.executeWithProvenance(plan)
        #expect(child.processIdentifier == childPID)
        event = .observed(try #require(BrowserLaunchObservation(processIdentifier: pid, mechanism: .process)))
      case .changed, .initiallyUnverified, .acquiredBeforeDispatch, .lostBeforeDispatch, .wrongColdReceiver:
        await #expect(throws: LaunchFailure.self) { try await launcher.executeWithProvenance(plan) }
        event = .launchUnproven(.process)
      }
      #expect(sink.records == [.init(event: event, context: provenanceContext)])
      #expect(responses.withLock { $0.isEmpty })
      let expectedLaunchCount = switch test {
      case .initiallyUnverified, .acquiredBeforeDispatch, .lostBeforeDispatch: 0
      default: 1
      }
      #expect(process.invocations.count == expectedLaunchCount)
    }

    @Test(arguments: LaunchAdapterKind.allCases)
    func provenanceSinkReceivesExactObservationForEveryMechanism(
      kind: LaunchAdapterKind
    ) async throws {
      let sink = RecordingBrowserLaunchProvenanceSink()
      let context = provenanceContext
      let launcher = provenanceLauncher(sink: sink)
      let plan: LaunchPlan =
        switch kind {
        case .process:
          .executable(application: executableURL, arguments: [])
        case .workspace:
          .workspace(application: applicationURL, url: url)
        case .duckDuckGo:
          .duckDuckGo(application: applicationURL, url: url, mode: .private)
        }

      let observation = try await launcher.executeWithProvenance(plan)

      #expect(
        sink.records
          == [
            .init(event: .observed(observation), context: context)
          ]
      )
    }

    @Test func provenanceWriteFailureDoesNotChangeSuccessfulProductLaunch() async throws {
      let sink = RecordingBrowserLaunchProvenanceSink(succeeds: false)
      let launcher = provenanceLauncher(sink: sink)

      let observation = try await launcher.executeWithProvenance(
        .executable(application: executableURL, arguments: [])
      )

      #expect(observation.processIdentifier == 4_001)
      #expect(sink.records.count == 1)
    }

    @Test func productionLaunchFailureWritesLaunchErrorBestEffortAndStillRethrows() async {
      let sink = RecordingBrowserLaunchProvenanceSink(succeeds: false)
      let launcher = BrowserLauncher(
        provenanceContext: provenanceContext,
        provenanceSink: sink,
        trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [:]),
        processRunner: BrowserLauncherTestRecordingProcessRunner(error: NSError(domain: "test", code: 1)),
        workspace: BrowserLauncherTestRecordingWorkspace(),
        executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
        duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(),
        descriptors: []
      )

      do {
        _ = try await launcher.executeWithProvenance(
          .executable(application: executableURL, arguments: [])
        )
        Issue.record("Expected sanitized product failure")
      } catch let failure as LaunchFailure {
        #expect(failure.message == "Could not open the selected browser target.")
      } catch {
        Issue.record("Expected LaunchFailure")
      }
      #expect(
        sink.records
          == [
            .init(event: .launchError(.process), context: provenanceContext)
          ]
      )
    }

    @Test(arguments: LaunchAdapterKind.allCases)
    func nonpositivePostLaunchObservationWritesUnprovenAndRethrowsSanitizedFailure(
      kind: LaunchAdapterKind
    ) async {
      let sink = RecordingBrowserLaunchProvenanceSink()
      let launcher = BrowserLauncher(
        provenanceContext: provenanceContext,
        provenanceSink: sink,
        trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [:]),
        processRunner: BrowserLauncherTestRecordingProcessRunner(processIdentifier: 0),
        workspace: BrowserLauncherTestRecordingWorkspace(processIdentifier: 0),
        executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
        duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(processIdentifier: 0),
        descriptors: []
      )
      let plan: LaunchPlan =
        switch kind {
        case .process:
          .executable(application: executableURL, arguments: [])
        case .workspace:
          .workspace(application: applicationURL, url: url)
        case .duckDuckGo:
          .duckDuckGo(application: applicationURL, url: url, mode: .private)
        }
      let mechanism: BrowserLaunchMechanism =
        switch kind {
        case .process: .process
        case .workspace: .workspace
        case .duckDuckGo: .duckDuckGo
        }

      do {
        _ = try await launcher.executeWithProvenance(plan)
        Issue.record("Expected sanitized unproven failure")
      } catch let failure as LaunchFailure {
        #expect(failure.message == "Could not open the selected browser target.")
      } catch {
        Issue.record("Expected LaunchFailure")
      }
      #expect(
        sink.records
          == [
            .init(event: .launchUnproven(mechanism), context: provenanceContext)
          ]
      )
    }

    @Test func prePlanFailureCannotFabricateMechanismOrProvenance() async {
      let sink = RecordingBrowserLaunchProvenanceSink()
      let launcher = BrowserLauncher(
        provenanceContext: provenanceContext,
        provenanceSink: sink,
        trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [:]),
        processRunner: BrowserLauncherTestRecordingProcessRunner(),
        workspace: BrowserLauncherTestRecordingWorkspace(),
        executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
        duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(),
        descriptors: []
      )

      do {
        _ = try await launcher.launch(
          url: url,
          application: BrowserLauncherTestapplication(family: .chromium),
          target: BrowserLauncherTesttarget(family: .chromium, profile: nil)
        )
        Issue.record("Expected pre-plan failure")
      } catch is LaunchFailure {
      } catch {
        Issue.record("Expected LaunchFailure")
      }
      #expect(sink.records.isEmpty)
    }

    @Test(arguments: [LaunchAdapterKind.workspace, .duckDuckGo])
    func ambiguousPostLaunchObservationWritesUnprovenInsteadOfLaunchError(
      kind: LaunchAdapterKind
    ) async {
      let sink = RecordingBrowserLaunchProvenanceSink()
      let launcher = BrowserLauncher(
        provenanceContext: provenanceContext,
        provenanceSink: sink,
        trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [:]),
        processRunner: BrowserLauncherTestRecordingProcessRunner(),
        workspace: BrowserLauncherTestRecordingWorkspace(
          error: kind == .workspace
            ? BrowserLaunchObservationError.workspaceCompletionDidNotReturnExactApplication
            : nil
        ),
        executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
        duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(
          routingError: kind == .duckDuckGo ? .processIdentityMismatch : nil
        ),
        descriptors: []
      )
      let plan: LaunchPlan =
        switch kind {
        case .workspace:
          .workspace(application: applicationURL, url: url)
        case .duckDuckGo:
          .duckDuckGo(application: applicationURL, url: url, mode: .private)
        case .process:
          fatalError("Unsupported test case")
        }
      let mechanism: BrowserLaunchMechanism =
        kind == .workspace ? .workspace : .duckDuckGo

      do {
        _ = try await launcher.executeWithProvenance(plan)
        Issue.record("Expected sanitized unproven failure")
      } catch let error as LaunchFailure {
        if kind == .workspace { #expect(error == BrowserLauncher.unverifiedDelivery) }
      } catch {
        Issue.record("Expected LaunchFailure")
      }
      #expect(
        sink.records
          == [
            .init(event: .launchUnproven(mechanism), context: provenanceContext)
          ]
      )
    }
  #endif
}

#if PICKVIA_E2E_AUTOMATION
  private let provenanceContext = BrowserLaunchProvenanceContext(
    sessionNonce: "session_0123456789",
    requestNonce: "request_0123456789",
    targetID: "com.microsoft.edgemac||normal",
    expectedBundleIdentifier: "com.microsoft.edgemac",
    mode: .normal
  )

  private final class RecordingBrowserLaunchProvenanceSink:
    BrowserLaunchProvenanceSinking, @unchecked Sendable
  {
    struct Record: Equatable {
      let event: BrowserLaunchProvenanceEvent
      let context: BrowserLaunchProvenanceContext
    }

    private(set) var records: [Record] = []
    private let succeeds: Bool

    init(succeeds: Bool = true) { self.succeeds = succeeds }

    func record(
      _ event: BrowserLaunchProvenanceEvent,
      context: BrowserLaunchProvenanceContext
    ) -> Bool {
      records.append(.init(event: event, context: context))
      return succeeds
    }
  }

  private func provenanceLauncher(
    sink: any BrowserLaunchProvenanceSinking
  ) -> BrowserLauncher {
    BrowserLauncher(
      provenanceContext: provenanceContext,
      provenanceSink: sink,
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [:]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(processIdentifier: 4_001),
      workspace: BrowserLauncherTestRecordingWorkspace(processIdentifier: 5_001),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(processIdentifier: 6_001),
      descriptors: []
    )
  }
#endif
