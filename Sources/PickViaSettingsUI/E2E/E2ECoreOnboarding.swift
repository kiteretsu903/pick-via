#if PICKVIA_E2E_AUTOMATION
  import AppKit
  import ApplicationServices
  import Foundation
  import PickViaCore
  import PickViaRuntime

  /// Drives the existing Welcome buttons against fixture-only default handlers.
  @MainActor
  final class E2ECoreOnboarding {
    private let directory: URL
    private let action: SettingsNavigationAction
    private let defaults: E2EPolicySystemSettings
    private var pressed: [String] = []
    private var steps: [Int] = []

    init?(directory: URL, action: SettingsNavigationAction, defaults: E2EPolicySystemSettings) {
      guard Self.marker(in: directory) else { return nil }
      self.directory = directory
      self.action = action
      self.defaults = defaults
    }

    func run() async {
      let model = action.model
      let initial = defaults.status()
      let owned = initial.isDefaultBrowser && initial.mailto == .isDefault
      do {
        guard model.onboardingStep == Onboarding.firstStep, !model.isOnboardingComplete,
          try defaults.claimsForFixture().isEmpty else { throw Failure("fresh onboarding state") }
        try verifyNoDeliveries()
        let window: NSWindow
        if let visible = welcomeWindow { window = visible }
        else {
          guard action.open(.general) else { throw Failure("open General for setup") }
          let settings = try await wait("General window") {
            self.action.navigation.settingsWindow.flatMap { $0.isVisible ? $0 : nil }
          }
          try await press("continue-setup", in: settings)
          window = try await wait("Welcome window") { self.welcomeWindow }
          settings.close()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        steps.append(model.onboardingStep)
        try await press("welcome-discover-continue", in: window)
        try await recordStep(Onboarding.browserReviewStep)
        try await press("welcome-browser-continue", in: window)
        try await recordStep(Onboarding.defaultBrowserStep)

        if owned {
          try await press("welcome-web-default", in: window)
          try await recordStep(Onboarding.mailReviewStep)
          try await press("welcome-mail-continue", in: window)
          try await recordStep(Onboarding.defaultMailStep)
          try await press("welcome-mail-default", in: window)
        } else {
          guard initial.http == .isDefault, initial.https == .notDefault, initial.mailto == .notDefault else {
            throw Failure("initial simulated owners")
          }
          try await press("welcome-web-default", in: window)
          _ = try await wait("refused default request") {
            !model.isRequestingDefault && model.errorMessage != nil
              && self.element("welcome-error", in: window) != nil ? true : nil
          }
          guard model.onboardingStep == Onboarding.defaultBrowserStep,
            try defaults.claimsForFixture() == [["http", "https"]], !defaults.status().isDefaultBrowser else {
            throw Failure("refusal retained the web step and owners")
          }
          steps.append(model.onboardingStep)
          try defaults.allowDefaultChangesForFixture()
          try await press("welcome-web-default", in: window)
          try await recordStep(Onboarding.mailReviewStep)
          guard defaults.status().isDefaultBrowser else { throw Failure("accepted simulated web defaults") }
          try await press("welcome-skip-mail", in: window)
        }
        try await recordStep(Onboarding.completedStep)
        _ = try await wait("completed Welcome dismissed") { !window.isVisible ? true : nil }
        guard model.isOnboardingComplete,
          try savedStep() == Onboarding.completedStep,
          try defaults.claimsForFixture() == (owned ? [] : [["http", "https"], ["http", "https"]]),
          defaults.status().mailto == (owned ? .isDefault : .notDefault) else {
          throw Failure("completed preferences and exact simulated claims")
        }
        try verifyNoDeliveries()
        try write(ok: true, owned: owned)
      } catch {
        try? write(ok: false, owned: owned, error: (error as? Failure)?.stage ?? String(describing: error))
      }
    }

    private var welcomeWindow: NSWindow? {
      NSApp.windows.first { $0.identifier?.rawValue == "welcome" && $0.isVisible }
    }

    private func recordStep(_ expected: Int) async throws {
      _ = try await wait("Welcome step \(expected)") { self.action.model.onboardingStep == expected ? true : nil }
      steps.append(action.model.onboardingStep)
      guard try savedStep() == expected else { throw Failure("saved Welcome step \(expected)") }
      try verifyNoDeliveries()
    }

    private func press(_ identifier: String, in window: NSWindow) async throws {
      let button = try await wait("native button \(identifier)") {
        self.element(identifier, in: window).flatMap {
          E2ENativeAccessibility.attribute($0, kAXEnabledAttribute) as? Bool == true ? $0 : nil
        }
      }
      guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
        throw Failure("press native button \(identifier)")
      }
      pressed.append(identifier)
    }

    private func element(_ identifier: String, in window: NSWindow) -> AXUIElement? {
      guard window.isVisible else { return nil }
      return E2ENativeAccessibility.element(identifier)
    }

    private func wait<Value>(_ stage: String, _ read: () -> Value?) async throws -> Value {
      let deadline = ContinuousClock.now + .seconds(12)
      while ContinuousClock.now < deadline {
        guard Self.marker(in: directory) else { throw CancellationError() }
        if let value = read() { return value }
        try await Task.sleep(for: .milliseconds(40))
      }
      throw Failure(stage)
    }

    private func savedStep() throws -> Int? {
      try JSONDecoder().decode([String: Int].self,
        from: Data(contentsOf: directory.appending(path: "onboarding-preferences.json")))[PreferenceKey.onboardingStep]
    }

    private func verifyNoDeliveries() throws {
      let receipts = directory.appending(path: "receipts", directoryHint: .isDirectory)
      guard try FileManager.default.contentsOfDirectory(at: receipts, includingPropertiesForKeys: nil).isEmpty else {
        throw Failure("setup dispatched to a receiver")
      }
    }

    private static func marker(in directory: URL) -> Bool {
      let file = directory.appending(path: "run-core-onboarding")
      let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      return values?.isRegularFile == true && values?.isSymbolicLink == false && values?.fileSize == 0
    }

    private func write(ok: Bool, owned: Bool, error: String? = nil) throws {
      let report = Report(ok: ok, owned: owned, pressed: pressed, steps: steps,
        claims: (try? defaults.claimsForFixture()) ?? [], error: error)
      try JSONEncoder().encode(report).write(to: directory.appending(path: "core-onboarding-report.json"), options: .atomic)
    }

    private struct Report: Encodable {
      let pid = ProcessInfo.processInfo.processIdentifier
      let ok: Bool
      let owned: Bool
      let pressed: [String]
      let steps: [Int]
      let claims: [[String]]
      let error: String?
    }
    private struct Failure: Error { let stage: String; init(_ stage: String) { self.stage = stage } }
  }
#endif
