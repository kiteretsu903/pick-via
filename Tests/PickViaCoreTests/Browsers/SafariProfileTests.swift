import AppKit
import Testing

@testable import PickViaCore

struct SafariProfileTests {
  @Test @MainActor func menuDiscoveryWaitsForSafariToFinishLaunching() async throws {
    let app = LaunchingSafari()
    Task { @MainActor in app.ready = true }
    let ax = try await SafariProfileRouter.accessibilityApplication(for: app)
    #expect(app.ready)
    var pid: pid_t = 0
    #expect(AXUIElementGetPid(ax, &pid) == .success)
    #expect(pid == app.processIdentifier)
  }

  @Test @MainActor func safariQuitDuringLaunchStopsMenuDiscovery() async {
    let app = LaunchingSafari()
    Task { @MainActor in app.exited = true }
    await #expect(throws: SafariProfileError.menuUnavailable) {
      _ = try await SafariProfileRouter.accessibilityApplication(for: app)
    }
  }

  @Test @MainActor func cancellationStopsWaitingForSafariLaunch() async {
    let app = LaunchingSafari()
    let wait = Task { @MainActor in
      _ = try await SafariProfileRouter.accessibilityApplication(for: app)
    }
    wait.cancel()
    await #expect(throws: CancellationError.self) { try await wait.value }
  }

  @Test func menuItemParsesValidIdentifiersAndRejectsMalformedOnes() {
    let work = SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false")
    #expect(work?.name == "Work")

    let spaced = SafariProfileMenuItem(identifier: "NewMy%20PersonalWindow?isDefaultProfile=true")
    #expect(spaced?.name == "My Personal")

    let invalid = [
      "",
      "NewWindow?isDefaultProfile=false",
      "New%20Window?isDefaultProfile=false",
      "WorkWindow?isDefaultProfile=false",
      "NewWorkTab?isDefaultProfile=false",
      "NewWorkWindow?isDefaultProfile=maybe",
      "NewWorkWindow",
    ]
    for identifier in invalid {
      #expect(SafariProfileMenuItem(identifier: identifier) == nil)
    }
  }

  @Test func uniqueRejectsEmptyAndDuplicateNamesOrIdentifiers() throws {
    #expect(throws: SafariProfileError.ambiguousMenu) {
      try SafariProfileMenuItem.unique([])
    }
    #expect(throws: SafariProfileError.ambiguousMenu) {
      try SafariProfileMenuItem.unique(["InvalidMenuIdentifier"])
    }
    #expect(throws: SafariProfileError.ambiguousMenu) {
      try SafariProfileMenuItem.unique([
        "NewWorkWindow?isDefaultProfile=false",
        "NewWorkWindow?isDefaultProfile=false",
      ])
    }
    #expect(throws: SafariProfileError.ambiguousMenu) {
      try SafariProfileMenuItem.unique([
        "NewWorkWindow?isDefaultProfile=false",
        "NewWorkWindow?isDefaultProfile=true",
      ])
    }

    let items = try SafariProfileMenuItem.unique([
      "NewWorkWindow?isDefaultProfile=false",
      "NewMy%20PersonalWindow?isDefaultProfile=true",
    ])
    #expect(items.map(\.name) == ["Work", "My Personal"])
  }

  @Test func matchesWindowProfileRequiresExactEncodedComponentMatch() throws {
    let work = try #require(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    let spaced = try #require(
      SafariProfileMenuItem(identifier: "NewMy%20PersonalWindow?isDefaultProfile=false")
    )

    #expect(work.matchesWindowProfile(identifier: "TabGroupPickerButton?Profile=Work&Icon=briefcase"))
    #expect(!work.matchesWindowProfile(identifier: "TabGroupPickerButton?Profile=Work%20Two&Icon=star"))
    #expect(!work.matchesWindowProfile(identifier: "Spoofed TabGroupPickerButton?Profile=Work&Icon=star"))
    #expect(
      spaced.matchesWindowProfile(identifier: "TabGroupPickerButton?Profile=My%20Personal&Icon=person")
    )
    #expect(
      !spaced.matchesWindowProfile(identifier: "TabGroupPickerButton?Profile=My Personal&Icon=person")
    )
  }

  @Test func preferencesRequireEnabledAndAccessibilityAndPersistRoundTrip() throws {
    let suiteName = "dev.bozhenpeng.PickVia.Tests.SafariPrefs.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let items = try SafariProfileMenuItem.unique([
      "NewWorkWindow?isDefaultProfile=false",
      "NewMy%20PersonalWindow?isDefaultProfile=true",
    ])
    let untrusted = SafariProfilePreferences(defaults: defaults, isAccessibilityTrusted: { false })
    #expect(!untrusted.isEnabled)
    untrusted.save(items)
    #expect(untrusted.discoveredProfiles.isEmpty)

    untrusted.setEnabled(true)
    #expect(untrusted.isEnabled)
    #expect(untrusted.discoveredProfiles.isEmpty)

    let trusted = SafariProfilePreferences(defaults: defaults, isAccessibilityTrusted: { true })
    #expect(trusted.discoveredProfiles.map(\.displayName) == ["Work", "My Personal"])
    #expect(trusted.discoveredProfiles.map(\.identifier) == items.map(\.identifier))

    trusted.setEnabled(false)
    #expect(trusted.discoveredProfiles.isEmpty)
  }

  @Test @MainActor func deliverAddressNeverRetriesOrConfirmsAfterFailure() throws {
    var confirmCalls = 0
    try SafariProfileRouter.deliverAddress(
      "https://example.com/a?b=1#c",
      setValue: { true },
      readValue: { "https://example.com/a?b=1#c" },
      confirm: {
        confirmCalls += 1
        return true
      }
    )
    #expect(confirmCalls == 1)

    confirmCalls = 0
    #expect(throws: SafariProfileError.deliveryUnconfirmed) {
      try SafariProfileRouter.deliverAddress(
        "https://example.com/",
        setValue: { false },
        readValue: { "https://example.com/" },
        confirm: {
          confirmCalls += 1
          return true
        }
      )
    }
    #expect(confirmCalls == 0)

    var setCalls = 0
    confirmCalls = 0
    #expect(throws: SafariProfileError.deliveryUnconfirmed) {
      try SafariProfileRouter.deliverAddress(
        "https://example.com/",
        setValue: {
          setCalls += 1
          return true
        },
        readValue: { "https://wrong.example/" },
        confirm: {
          confirmCalls += 1
          return true
        }
      )
    }
    #expect(setCalls == 1)
    #expect(confirmCalls == 0)

    confirmCalls = 0
    #expect(throws: SafariProfileError.deliveryUnconfirmed) {
      try SafariProfileRouter.deliverAddress(
        "https://example.com/",
        setValue: { true },
        readValue: { "https://example.com/" },
        confirm: {
          confirmCalls += 1
          return false
        }
      )
    }
    #expect(confirmCalls == 1)
  }

  @Test func catalogReconcilesSafariProfilesWhenEnabledAndMarksMissingWhenDisabled() throws {
    let safariDescriptor = try #require(BrowserDescriptor.descriptor(forBundleIdentifier: "com.apple.Safari"))
    let safariURL = URL(fileURLWithPath: "/Applications/Safari.app", isDirectory: true)
    let workID = "NewWorkWindow?isDefaultProfile=false"
    let profile = DiscoveredProfile(identifier: workID, displayName: "Work", directoryURL: nil)
    let locator = SafariCatalogStubLocator(url: safariURL)

    let enabledCatalog = BrowserCatalog(
      descriptors: [safariDescriptor],
      applicationLocator: locator,
      safariProfiles: { [profile] }
    )
    let enabledScan = enabledCatalog.scanResult()
    #expect(enabledScan.browsers.count == 1)
    #expect(enabledScan.browsers[0].profiles == [profile])

    let enabledConfig = BrowserCatalog.reconcile(discovered: enabledScan.browsers, with: .initial)
    let workTarget = enabledConfig.targets.first { $0.profileIdentifier == workID }
    #expect(workTarget?.availability == .available)
    #expect(workTarget?.profileDisplayName == "Work")
    #expect(workTarget?.mode == .normal)

    let disabledCatalog = BrowserCatalog(
      descriptors: [safariDescriptor],
      applicationLocator: locator,
      safariProfiles: { [] }
    )
    let disabledScan = disabledCatalog.scanResult()
    let disabledConfig = BrowserCatalog.reconcile(discovered: disabledScan.browsers, with: enabledConfig)
    let retainedWork = disabledConfig.targets.first { $0.id == workTarget?.id }
    #expect(retainedWork?.availability == .unavailable)
    #expect(retainedWork?.profileIdentifier == workID)
    #expect(disabledConfig.targets.first { $0.profileIdentifier == nil }?.availability == .available)
  }

  @Test @MainActor func routingCoordinatorSurfacesSafariProfileErrorMessage() async {
    let workID = "NewWorkWindow?isDefaultProfile=false"
    let safariApp = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let safariTarget = RouteTarget(
      id: "com.apple.Safari|\(workID)|normal",
      browserID: safariApp.id,
      label: "Work",
      profileIdentifier: workID,
      profileDisplayName: "Work",
      profileIdentity: workID,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let provider = MutableTargetSnapshot()
    provider.publish(PickViaConfig(schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [safariApp], targets: [safariTarget]))
    let coordinator = RoutingCoordinator(
      targetProvider: provider,
      chooser: SafariCoordinatorChooserSpy(),
      launcher: SafariFailingLauncher()
    )
    let url = URL(string: "https://safari.invalid/check")!
    coordinator.enqueue(url)
    await coordinator.selected(targetID: safariTarget.id)

    #expect(coordinator.currentRequest?.url == url)
    #expect(coordinator.currentError?.message == SafariProfileError.deliveryUnconfirmed.userMessage)
  }

  @Test func macOSControlPermissionCoversAllThreeVersionEras() {
    let legacyVersions = [
      OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0),
      OperatingSystemVersion(majorVersion: 15, minorVersion: 5, patchVersion: 0),
      OperatingSystemVersion(majorVersion: 26, minorVersion: 9, patchVersion: 0),
    ]
    for version in legacyVersions {
      #expect(MacOSControlPermission.era(for: version) == .accessibility)
      #expect(MacOSControlPermission.name(for: version) == "Accessibility")
      #expect(
        SafariProfileError.accessibilityRequiredMessage(for: version)
          == "Allow PickVia in System Settings → Privacy & Security → Accessibility, then refresh Safari profiles."
      )
    }

    let deviceControlVersions = [
      OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0),
      OperatingSystemVersion(majorVersion: 27, minorVersion: 1, patchVersion: 0),
      OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 9),
    ]
    for version in deviceControlVersions {
      #expect(MacOSControlPermission.era(for: version) == .deviceControlAndDataAccess)
      #expect(MacOSControlPermission.name(for: version) == "Device Control and Data Access")
      #expect(
        SafariProfileError.accessibilityRequiredMessage(for: version)
          == "Allow PickVia in System Settings → Privacy & Security → Device Control and Data Access, then refresh Safari profiles."
      )
    }

    let protectionOverrideVersions = [
      OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0),
      OperatingSystemVersion(majorVersion: 27, minorVersion: 4, patchVersion: 0),
      OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0),
    ]
    for version in protectionOverrideVersions {
      #expect(MacOSControlPermission.era(for: version) == .systemAndAppProtectionOverride)
      #expect(MacOSControlPermission.name(for: version) == "System & App Protection Override")
      #expect(
        SafariProfileError.accessibilityRequiredMessage(for: version)
          == "Allow PickVia for Safari in System Settings → Privacy & Security → System & App Protection Override, then refresh Safari profiles."
      )
    }
  }

  @Test @MainActor func routerRespectsInjectedSafariScopedTrustCheck() async throws {
    let suiteName = "dev.bozhenpeng.PickVia.Tests.SafariRouterTrust.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    final class TrustState: @unchecked Sendable {
      var safariTrusted = false
      var checks = 0
    }
    let state = TrustState()
    let trustCheck: @Sendable () -> Bool = {
      state.checks += 1
      return state.safariTrusted
    }

    let prefs = SafariProfilePreferences(defaults: defaults, isAccessibilityTrusted: trustCheck)
    prefs.setEnabled(true)
    let router = SafariProfileRouter(preferences: prefs, isAccessibilityTrusted: trustCheck)

    await #expect(throws: SafariProfileError.accessibilityRequired) {
      _ = try await router.refresh()
    }
    let ifRunning = try await router.refreshIfRunning()
    #expect(ifRunning == nil)
    await #expect(throws: SafariProfileError.accessibilityRequired) {
      _ = try await router.open(
        url: URL(string: "https://example.com/")!,
        applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
        menuIdentifier: "NewWorkWindow?isDefaultProfile=false"
      )
    }
    #expect(state.checks == 3)
  }
}

private struct SafariCatalogStubLocator: ApplicationLocating {
  let url: URL
  func applicationURL(forBundleIdentifier bundleIdentifier: String) -> URL? {
    bundleIdentifier == "com.apple.Safari" ? url : nil
  }
  func matchesBrowserInstallation(at application: URL, bundleIdentifier: String) -> Bool {
    bundleIdentifier == "com.apple.Safari"
  }
}

private final class LaunchingSafari: NSRunningApplication, @unchecked Sendable {
  var ready = false
  var exited = false
  override var isFinishedLaunching: Bool { ready }
  override var isTerminated: Bool { exited }
  override var processIdentifier: pid_t { getpid() }
}

private struct SafariFailingLauncher: RouteLaunching {
  func launch(url: URL, application: RoutedApplication, target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?) async throws {
    throw SafariProfileError.deliveryUnconfirmed
  }
}

@MainActor
private final class SafariCoordinatorChooserSpy: ChooserPresenting {
  func captureChooserAnchor() -> ChooserAnchor? { nil }
  func present(request: RoutingRequest, applications: [RoutedApplication], targets: [RouteTarget],
    error: LaunchFailure?, onSelection: @escaping (String) -> Void, onCancel: @escaping () -> Void) {}
  func dismiss() {}
  func expectRoutedApplicationActivation(at applicationURL: URL) {}
}
