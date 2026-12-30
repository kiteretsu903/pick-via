import Foundation
import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI
@testable import PickViaCore

@MainActor
extension AppModelTests {
  func testPublishedFirefoxProfileWithPathShapedNameKeepsItsIdentityWhenEdited() throws {
    let directory = FileManager.default.temporaryDirectory.appending(
      path: "pick-via-firefox-name-privacy-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let name = "/Users/private-user/Firefox/Profile Name"
    let identity = FirefoxProfileIdentity.identifier(for: URL(fileURLWithPath: "/Firefox/Profiles/work"))
    let document = """
      {
        "schemaVersion": 2,
        "browsers": [{
          "id": "org.mozilla.firefox", "family": "firefox", "displayName": "Firefox",
          "bundleIdentifier": "org.mozilla.firefox", "isAvailable": true
        }],
        "targets": [{
          "id": "manual-firefox", "browserID": "org.mozilla.firefox", "label": "Work",
          "profileIdentifier": "\(name)", "profileDisplayName": "\(name)",
          "profileIdentity": "\(identity)", "mode": "normal", "isEnabled": true,
          "sortOrder": 0, "origin": "manual", "availability": "available"
        }]
      }
      """
    try Data(document.utf8).write(to: directory.appending(path: "PickViaConfig.json"))
    let store = JSONConfigStore(directory: directory)
    let model = makeModel(store: store)
    model.load()

    try model.renameTarget(id: "manual-firefox", label: "Renamed Work")

    let saved = try XCTUnwrap(store.load().targets.first)
    XCTAssertEqual(saved.id, "manual-firefox")
    XCTAssertEqual(saved.profileIdentity, identity)
    XCTAssertEqual(saved.label, "Renamed Work")
    XCTAssertEqual(saved.profileIdentifier, name)
    XCTAssertEqual(saved.profileDisplayName, name)
  }

  func testAuthoritativeFirefoxDiscoveryAndRescanPersistPathShapedNamesWithoutLosingLaunchNames() throws {
    for startsFromRelease in [false, true] {
      let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: directory) }
      let firstPath = URL(fileURLWithPath: "/Firefox/Profiles/one", isDirectory: true)
      let secondPath = URL(fileURLWithPath: "/Firefox/Profiles/two", isDirectory: true)
      let firstIdentity = FirefoxProfileIdentity.identifier(for: firstPath)
      let secondIdentity = FirefoxProfileIdentity.identifier(for: secondPath)
      let store = JSONConfigStore(directory: directory)
      if startsFromRelease {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(ReleasedFirefoxDiskFixture.profileChangeDocument(selectedIdentity: firstIdentity).utf8)
          .write(to: directory.appending(path: "PickViaConfig.json"))
      }
      var firstName = "Team/Work"
      func discovered() -> [DiscoveredBrowser] {
        [AppModelTestFixtures.discoveredFirefox(profiles: [
          DiscoveredProfile(identifier: firstIdentity, displayName: firstName,
            directoryURL: firstPath, launchIdentifier: firstName),
          DiscoveredProfile(identifier: secondIdentity, displayName: "Team/Work",
            directoryURL: secondPath, launchIdentifier: "Team/Work"),
        ])]
      }
      let catalog = AppModelTestBrowserCatalogStub(discovered: discovered()) {
        BrowserCatalog.reconcile(discovered: discovered(), with: $0)
      }
      let model = makeModel(store: store, catalog: catalog)
      model.load()
      XCTAssertNil(model.errorMessage)
      let firstID = BrowserCatalog.targetID(bundleIdentifier: AppModelTestFixtures.firefox.id,
        profileIdentifier: firstIdentity, mode: .normal)
      let secondID = BrowserCatalog.targetID(bundleIdentifier: AppModelTestFixtures.firefox.id,
        profileIdentifier: secondIdentity, mode: .normal)
      for id in [firstID, secondID] {
        let runtime = try XCTUnwrap(model.targets.first { $0.id == id })
        XCTAssertEqual(runtime.profileIdentifier, "Team/Work")
        XCTAssertEqual(runtime.availability, .available)
        let persisted = try XCTUnwrap(store.load().targets.first { $0.id == id })
        XCTAssertEqual(persisted.profileIdentity, runtime.profileIdentity)
        XCTAssertEqual(persisted.profileIdentifier, "Team/Work")
        XCTAssertEqual(persisted.profileDisplayName, "Team/Work")
      }

      firstName = "Team/New"
      catalog.setScanResult(BrowserScanResult(browsers: discovered()))
      try model.rescan()
      XCTAssertNil(model.errorMessage)
      XCTAssertEqual(model.targets.first { $0.id == firstID }?.profileIdentifier, firstName)
      XCTAssertEqual(try store.load().targets.first { $0.id == firstID }?.profileIdentifier, firstName)
      let restarted = makeModel(store: store, catalog: catalog)
      restarted.load()
      XCTAssertNil(restarted.errorMessage)
      XCTAssertEqual(restarted.targets.first { $0.id == firstID }?.profileIdentifier, firstName)
    }
  }

  func testSchemaTwoFirefoxPrivateTargetCanStoreAnExplicitProfileSelection() throws {
    let directory = FileManager.default.temporaryDirectory.appending(
      path: "pick-via-schema-two-firefox-profile-change-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let selectedIdentity = FirefoxProfileIdentity.identifier(
      for: URL(fileURLWithPath: "/Firefox/Profiles/selected", isDirectory: true)
    )
    try Data(
      ReleasedFirefoxDiskFixture.profileChangeDocument(selectedIdentity: selectedIdentity).utf8
    ).write(to: directory.appending(path: "PickViaConfig.json"), options: .atomic)

    let store = JSONConfigStore(directory: directory)
    let model = makeModel(
      store: store,
      catalog: AppModelTestBrowserCatalogStub(
        scanResult: BrowserScanResult(
          browsers: [
            DiscoveredBrowser(
              application: AppModelTestFixtures.firefox,
              profiles: [
                DiscoveredProfile(
                  identifier: selectedIdentity,
                  displayName: "Selected Display",
                  directoryURL: nil,
                  launchIdentifier: "selected-launch"
                )
              ]
            )
          ]
        )
      )
    )
    model.load()

    try model.setTargetProfile(id: "manual-profile-change", profileIdentifier: "selected-launch")
    let saved = try XCTUnwrap(store.load().targets.first { $0.id == "manual-profile-change" })
    XCTAssertEqual(saved.mode, .private)
    XCTAssertEqual(saved.profileIdentifier, "selected-launch")
    XCTAssertEqual(saved.profileIdentity, selectedIdentity)
    XCTAssertNil(saved.profileLaunchPath)
  }

  func testRealStoreProfileChangeStillUsesSelectedAuthoritativeProfileMetadata() throws {
    let directory = FileManager.default.temporaryDirectory.appending(
      path: "pick-via-profile-change-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
    defer { try? FileManager.default.removeItem(at: directory) }
    let manual = RouteTarget(
      id: "manual-edit",
      browserID: AppModelTestFixtures.chrome.id,
      label: "Manual",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      mode: .normal,
      isEnabled: true,
      sortOrder: 30,
      origin: .manual,
      availability: .available
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: AppModelTestFixtures.profileEditConfig.browsers,
      targets: AppModelTestFixtures.profileEditConfig.targets + [manual]
    )
    let store = JSONConfigStore(directory: directory)
    try store.save(config)
    let model = makeModel(store: store)
    model.load()

    try model.setTargetProfile(id: manual.id, profileIdentifier: "Profile 2")

    let reloaded = try store.load()
    let edited = try XCTUnwrap(reloaded.targets.first { $0.id == manual.id })
    XCTAssertEqual(edited.profileIdentifier, "Profile 2")
    XCTAssertEqual(edited.profileDisplayName, "Personal")
    XCTAssertEqual(edited.mode, .normal)
  }

  func testManualProfilePrivateTargetIsRejectedByExactDescriptorCapability() throws {
    let browser = AppModelTestFixtures.chromeBeta
    let normal = AppModelTestcapabilityTarget(browser: browser, profileIdentifier: nil, mode: .normal)
    let privateTarget = AppModelTestcapabilityTarget(browser: browser, profileIdentifier: nil, mode: .private)
    let profile = AppModelTestcapabilityTarget(
      browser: browser,
      profileIdentifier: "Profile 1",
      mode: .normal
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [browser],
      targets: [normal, privateTarget, profile]
    )
    let store = AppModelTestConfigStoreStub(config: config)
    let model = makeModel(store: store)
    model.load()

    XCTAssertThrowsError(
      try model.addManualTarget(
        browserID: browser.id,
        profileIdentifier: "Profile 1",
        label: "Capability driven",
        mode: .private
      )
    )
    XCTAssertEqual(model.config, config)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testDynamicPrivateTargetRequiresAvailableCanonicalDiscoveryEvidence() throws {
    let browser = RoutedApplication(
      id: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
      family: .duckDuckGo,
      displayName: "DuckDuckGo",
      bundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
      applicationURL: URL(fileURLWithPath: "/Applications/DuckDuckGo.app"),
      executableURL: nil,
      isAvailable: true
    )
    let normal = AppModelTestcapabilityTarget(browser: browser, profileIdentifier: nil, mode: .normal)
    let unavailable = AppModelTestcapabilityTarget(
      browser: browser, profileIdentifier: nil, mode: .private, sortOrder: 1, availability: .unavailable
    )
    for targets in [[normal], [normal, unavailable]] {
      let config = PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion, applications: [browser], targets: targets
      )
      let model = makeModel(
        store: AppModelTestConfigStoreStub(config: config),
        preferences: AppModelTestPreferencesStub(booleans: [PreferenceKey.autoRescanAndClean: false])
      )
      model.load()
      XCTAssertThrowsError(try model.addManualTarget(
        browserID: browser.id, profileIdentifier: nil, label: "Private", mode: .private
      ))
      XCTAssertEqual(model.config, config)
    }

    let available = AppModelTestcapabilityTarget(
      browser: browser, profileIdentifier: nil, mode: .private, sortOrder: 1
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion, applications: [browser], targets: [normal, available]
    )
    let model = makeModel(store: AppModelTestConfigStoreStub(config: config))
    model.load()
    XCTAssertNoThrow(try model.addManualTarget(
      browserID: browser.id, profileIdentifier: nil, label: "Private", mode: .private
    ))
  }

  func testManualTargetRequiresKnownProfileIdentity() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    model.load()

    XCTAssertThrowsError(
      try model.addManualTarget(
        browserID: AppModelTestFixtures.chrome.id,
        profileIdentifier: "Missing",
        label: "Missing profile",
        mode: .normal
      ))
    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testInvalidTargetProfileEditIsRejectedWithoutMutation() throws {
    let manual = RouteTarget(
      id: "manual-invalid",
      browserID: AppModelTestFixtures.chrome.id,
      label: "Manual",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      mode: .normal,
      isEnabled: true,
      sortOrder: 30,
      origin: .manual,
      availability: .available
    )
    let original = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: AppModelTestFixtures.profileEditConfig.browsers,
      targets: AppModelTestFixtures.profileEditConfig.targets + [manual]
    )
    let store = AppModelTestConfigStoreStub(config: original)
    let model = makeModel(store: store)
    model.load()

    XCTAssertThrowsError(try model.setTargetProfile(id: manual.id, profileIdentifier: "Missing"))

    XCTAssertEqual(model.config, original)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testStoredManualProfilePrivateTargetCannotBeMutatedOrEnabled() throws {
    let browser = AppModelTestFixtures.chromeBeta
    let manual = RouteTarget(
      id: "manual",
      browserID: browser.id,
      label: "My Window",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      mode: .private,
      isEnabled: false,
      sortOrder: 41,
      origin: .manual,
      availability: .unavailable
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [browser],
      targets: [
        AppModelTestcapabilityTarget(browser: browser, profileIdentifier: "Profile 2", mode: .normal),
        manual,
      ]
    )
    let store = AppModelTestConfigStoreStub(config: config)
    let model = makeModel(
      store: store,
      preferences: AppModelTestPreferencesStub(booleans: [PreferenceKey.autoRescanAndClean: false])
    )
    model.load()

    XCTAssertThrowsError(
      try model.setTargetProfile(id: manual.id, profileIdentifier: "Profile 2")
    )
    XCTAssertThrowsError(try model.setTargetEnabled(id: manual.id, isEnabled: true))
    XCTAssertEqual(model.config, config)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testManualModeAndProfileEditsRejectUnsupportedExactRoute() throws {
    let browser = AppModelTestFixtures.chromeBeta
    let profileNormal = RouteTarget(
      id: "manual-profile-normal",
      browserID: browser.id,
      label: "Profile Normal",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      mode: .normal,
      isEnabled: true,
      sortOrder: 30,
      origin: .manual,
      availability: .available
    )
    let browserPrivate = RouteTarget(
      id: "manual-browser-private",
      browserID: browser.id,
      label: "Browser Private",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .private,
      isEnabled: true,
      sortOrder: 31,
      origin: .manual,
      availability: .available
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [browser],
      targets: [
        AppModelTestcapabilityTarget(browser: browser, profileIdentifier: "Profile 2", mode: .normal),
        profileNormal, browserPrivate,
      ]
    )
    let store = AppModelTestConfigStoreStub(config: config)
    let model = makeModel(store: store)
    model.load()

    XCTAssertThrowsError(try model.setTargetMode(id: profileNormal.id, mode: .private))
    XCTAssertThrowsError(
      try model.setTargetProfile(id: browserPrivate.id, profileIdentifier: "Profile 2")
    )
    XCTAssertEqual(model.config, config)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testManualTargetCannotValidateAnotherManualTargetProfileIdentity() throws {
    let manualOnly = RouteTarget(
      id: "manual-source",
      browserID: AppModelTestFixtures.chrome.id,
      label: "Manual Source",
      profileIdentifier: "Profile 9",
      profileDisplayName: "Manual Only",
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .manual,
      availability: .available
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion, applications: [AppModelTestFixtures.chrome],
      targets: [manualOnly])
    let store = AppModelTestConfigStoreStub(config: config)
    let model = makeModel(store: store)
    model.load()

    XCTAssertThrowsError(
      try model.addManualTarget(
        browserID: AppModelTestFixtures.chrome.id,
        profileIdentifier: "Profile 9",
        label: "Second Manual",
        mode: .normal
      ))
    XCTAssertEqual(model.config, config)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testBrowserProfileChoicesExposeOnlyDetectedAvailableIdentities() {
    let manual = RouteTarget(
      id: "manual",
      browserID: AppModelTestFixtures.chrome.id,
      label: "Manual",
      profileIdentifier: "Manual Profile",
      profileDisplayName: "Manual Profile",
      mode: .normal,
      isEnabled: true,
      sortOrder: 3,
      origin: .manual,
      availability: .available
    )
    let unavailable = AppModelTestcapabilityTarget(
      browser: AppModelTestFixtures.chrome, profileIdentifier: "Missing", mode: .normal, sortOrder: 4,
      availability: .unavailable
    )

    let choices = availableProfileChoices(
      browserID: AppModelTestFixtures.chrome.id,
      targets: AppModelTestFixtures.profileEditConfig.targets + [manual, unavailable]
    )

    XCTAssertEqual(
      choices,
      [
        BrowserProfileChoice(identifier: "Profile 1", displayName: "Work"),
        BrowserProfileChoice(identifier: "Profile 2", displayName: "Personal"),
      ])
  }

  func testFirefoxManualTargetRetainsTransientLaunchPathThroughEditsAndSnapshotButJSONOmitsIt()
    throws
  {
    let path = URL(
      fileURLWithPath: "/Users/private-user/Library/Application Support/Firefox/Profiles/one",
      isDirectory: true
    ).standardizedFileURL
    let identity = FirefoxProfileIdentity.identifier(for: path)
    let discovered = AppModelTestFixtures.discoveredFirefox(
      profiles: [
        DiscoveredProfile(
          identifier: identity,
          displayName: "Work",
          directoryURL: path,
          launchIdentifier: "Work"
        )
      ])
    let config = BrowserCatalog.reconcile(discovered: [discovered], with: .initial)
    let store = AppModelTestConfigStoreStub(config: config)
    let snapshot = MutableTargetSnapshot()
    let scan = BrowserScanResult(browsers: [discovered])
    let model = makeModel(
      store: store,
      catalog: AppModelTestBrowserCatalogStub(
        scanResult: scan,
        reconciler: { BrowserCatalog.reconcile(discovered: scan.browsers, with: $0) }
      ),
      targetSnapshot: snapshot
    )
    model.load()

    let id = try model.addManualTarget(
      browserID: discovered.application.id,
      profileIdentifier: identity,
      label: "Pinned",
      mode: .normal
    )
    try model.renameTarget(id: id, label: "Pinned Renamed")

    let manual = try XCTUnwrap(model.targets.first { $0.id == id })
    let runtime = try XCTUnwrap(
      snapshot.availableSnapshot(for: .web).targets.first { $0.id == id }
    )
    let saved = try XCTUnwrap(store.saved.last)
    let document = try XCTUnwrap(String(data: JSONEncoder().encode(saved), encoding: .utf8))
    XCTAssertEqual(manual.profileIdentifier, "Work")
    XCTAssertEqual(manual.profileDisplayName, "Work")
    XCTAssertEqual(manual.profileIdentity, identity)
    XCTAssertEqual(manual.profileLaunchPath, path.path)
    XCTAssertEqual(runtime.profileLaunchPath, path.path)
    XCTAssertFalse(document.contains(path.path))
    XCTAssertFalse(document.contains("private-user"))
    XCTAssertFalse(document.contains("profileLaunchPath"))
  }

  func testUnprofiledManualTargetsSurviveRescanAndRemainRoutableForBothFamilies() throws {
    let firefoxPath = URL(fileURLWithPath: "/profiles/work", isDirectory: true).standardizedFileURL
    let cases = [
      AppModelTestFixtures.discoveredChromeWithProfiles,
      AppModelTestFixtures.discoveredFirefox(
        profiles: [
          DiscoveredProfile(
            identifier: FirefoxProfileIdentity.identifier(for: firefoxPath),
            displayName: "Work",
            directoryURL: firefoxPath,
            launchIdentifier: "Work"
          )
        ]),
    ]

    for discovered in cases {
      let initial = BrowserCatalog.reconcile(discovered: [discovered], with: .initial)
      let store = AppModelTestConfigStoreStub(config: initial)
      let snapshot = MutableTargetSnapshot()
      let catalog = AppModelTestBrowserCatalogStub(
        discovered: [discovered],
        reconciler: { BrowserCatalog.reconcile(discovered: [discovered], with: $0) }
      )
      let model = makeModel(store: store, catalog: catalog, targetSnapshot: snapshot)
      model.load()

      let id = try model.addManualTarget(
        browserID: discovered.application.id,
        profileIdentifier: nil,
        label: "Browser Default",
        mode: .normal
      )
      try model.rescan()

      XCTAssertEqual(
        try XCTUnwrap(model.targets.first { $0.id == id }).availability,
        .available,
        discovered.application.family.rawValue
      )
      XCTAssertTrue(snapshot.availableSnapshot(for: .web).targets.contains { $0.id == id })
    }
  }

  func testUnprofiledManualTargetCanBeAddedForSupportedChromiumBrowser() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    model.load()

    let id = try model.addManualTarget(
      browserID: AppModelTestFixtures.chrome.id,
      profileIdentifier: nil,
      label: "Chrome Default",
      mode: .private
    )

    let added = try XCTUnwrap(model.targets.first { $0.id == id })
    XCTAssertNil(added.profileIdentifier)
    XCTAssertNil(added.profileIdentity)
    XCTAssertEqual(added.mode, .private)
    XCTAssertEqual(added.availability, .available)
  }

}
