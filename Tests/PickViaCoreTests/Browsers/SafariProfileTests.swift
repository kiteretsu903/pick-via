import Foundation
import Testing

@testable import PickViaCore

struct SafariProfileTests {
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
