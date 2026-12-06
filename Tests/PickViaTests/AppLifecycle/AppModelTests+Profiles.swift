import Foundation
import XCTest

@testable import PickVia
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
    let model = makeModel(store: store, catalog: AppModelTestBrowserCatalogStub(
      scanResult: BrowserScanResult(browsers: [], profileAccessIssues: [], isAuthoritative: false)))
    try model.load()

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
      try model.load()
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
      catalog.setScanResult(BrowserScanResult(browsers: discovered(), profileAccessIssues: []))
      try model.rescan()
      XCTAssertNil(model.errorMessage)
      XCTAssertEqual(model.targets.first { $0.id == firstID }?.profileIdentifier, firstName)
      XCTAssertEqual(try store.load().targets.first { $0.id == firstID }?.profileIdentifier, firstName)
      let restarted = makeModel(store: store, catalog: catalog)
      try restarted.load()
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
          ],
          profileAccessIssues: [],
          isAuthoritative: true
        ),
        reconciler: { $0 }
      )
    )
    try model.load()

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
    try model.load()

    try model.setTargetProfile(id: manual.id, profileIdentifier: "Profile 2")

    let reloaded = try store.load()
    let edited = try XCTUnwrap(reloaded.targets.first { $0.id == manual.id })
    XCTAssertEqual(edited.profileIdentifier, "Profile 2")
    XCTAssertEqual(edited.profileDisplayName, "Personal")
    XCTAssertEqual(edited.mode, .normal)
  }

  func testStartupReadOnlySaveFailurePublishesPathFreeUnavailableFirefoxFallback() throws {
    try assertStartupFirefoxMigrationSaveFailure(
      CocoaError(.fileWriteNoPermission)
    )
  }

  func testStartupDiskFullSaveFailurePublishesPathFreeUnavailableFirefoxFallback() throws {
    try assertStartupFirefoxMigrationSaveFailure(
      CocoaError(.fileWriteOutOfSpace)
    )
  }

  func testFirefoxEditionsKeepBundleKeyedRowsForOneSharedPhysicalRoot() throws {
    let bundleIdentifiers = [
      "org.mozilla.firefox",
      "org.mozilla.firefoxdeveloperedition",
      "org.mozilla.nightly",
    ]
    let browsers = bundleIdentifiers.map {
      AppModelTestFixtures.installedBrowser($0, status: .accessRequired)
    }
    let scan = BrowserScanResult(
      browsers: browsers,
      profileAccessIssues: bundleIdentifiers.map {
        .accessRequired(bundleIdentifier: $0)
      },
      isAuthoritative: true
    )
    let stableTargeted = AppModelTestFixtures.installedBrowser(
      "org.mozilla.firefox",
      status: .loaded,
      profiles: [
        DiscoveredProfile(
          identifier: "synthetic-firefox",
          displayName: "PickVia E2E",
          directoryURL: nil
        )
      ]
    )
    let access = AppModelTestProfileAccessManagerSpy()
    let catalog = AppModelTestBrowserCatalogStub(
      scanResult: scan,
      targeted: ["org.mozilla.firefox": stableTargeted]
    )
    let model = makeModel(
      catalog: catalog,
      access: access,
      profileRootValidator: profileRootValidator(validRoots: ["/SharedFirefox"])
    )
    try model.load()
    model.openProfileAccessManager()

    XCTAssertEqual(model.profileAccessRows.map(\.bundleIdentifier), bundleIdentifiers)
    XCTAssertEqual(Set(model.profileAccessRows.map(\.id)).count, 3)
    XCTAssertEqual(
      Set(model.profileAccessRows.map(\.expectedRootSuffix)),
      ["Library/Application Support/Firefox"]
    )
    XCTAssertEqual(Set(model.profileAccessRows.map(\.requiredMarker)), ["profiles.ini"])

    try model.grantProfileAccess(
      for: "org.mozilla.firefox",
      root: URL(fileURLWithPath: "/SharedFirefox")
    )

    XCTAssertEqual(access.installed.map(\.bundleIdentifier), ["org.mozilla.firefox"])
    XCTAssertEqual(
      model.profileAccessRows[0].state, .granted(profileCount: 1, persistence: .persistent))
    XCTAssertEqual(model.profileAccessRows[1].state, .accessNeeded)
    XCTAssertEqual(model.profileAccessRows[2].state, .accessNeeded)
    XCTAssertTrue(model.profileAccessRows[0].hasStoredGrant)
    XCTAssertFalse(model.profileAccessRows[1].hasStoredGrant)
    XCTAssertFalse(model.profileAccessRows[2].hasStoredGrant)
  }

  func testFinishSaveFailureUsesAuthoritativeLoadedProfileCount() throws {
    let accessRequired = BrowserScanResult(
      browsers: [AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired)],
      profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
    )
    let loaded = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser(
          "com.google.Chrome",
          status: .loaded,
          profiles: AppModelTestFixtures.discoveredChrome.profiles
        )
      ],
      profileAccessIssues: []
    )
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let snapshot = MutableTargetSnapshot()
    snapshot.publish(AppModelTestFixtures.editableConfig)
    let routing = AppModelTestRoutingSpy()
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: AppModelTestFixtures.editableConfig,
      scanResult: accessRequired,
      targeted: ["com.google.Chrome": AppModelTestFixtures.discoveredChromeWithProfiles]
    )
    let model = makeModel(
      store: store,
      catalog: catalog,
      routing: routing,
      targetSnapshot: snapshot,
      access: AppModelTestProfileAccessManagerSpy(),
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()
    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )
    model.profileAccessDidPresent()
    catalog.reconciled = AppModelTestFixtures.profileEditConfig
    catalog.setScanResult(loaded)
    store.saveError = AppModelTestTestError.denied
    store.resetSaved()

    XCTAssertThrowsError(try model.finishProfileAccessAndRescan())

    XCTAssertEqual(
      model.profileAccessRows.first?.state,
      .granted(profileCount: 1, persistence: .persistent)
    )
    XCTAssertTrue(model.profileAccessRows.first?.hasStoredGrant == true)
    XCTAssertTrue(model.canFinishProfileAccess)
    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
    XCTAssertEqual(snapshot.availableSnapshot(for: .web).targets.map(\.id), ["work"])
    XCTAssertEqual(routing.refreshCallCount, 0)
    XCTAssertTrue(store.saved.isEmpty)
    XCTAssertEqual(model.profileAccessPresentation, .presented)
    XCTAssertNotNil(model.errorMessage)
    XCTAssertFalse(model.errorMessage?.contains("denied") ?? false)
  }

  func testSafariPrivateEditIsRejectedWithoutMutatingConfig() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.safariConfig)
    let model = makeModel(store: store)
    try model.load()
    let original = model.config

    XCTAssertThrowsError(try model.setTargetMode(id: "safari", mode: .private))

    XCTAssertEqual(model.config, original)
    XCTAssertTrue(store.saved.isEmpty)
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
    try model.load()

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

  func testManualTargetRejectsPrivateModeWhenDiscoveryDidNotPublishIt() throws {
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
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [browser],
      targets: [normal]
    )
    let store = AppModelTestConfigStoreStub(config: config)
    let model = makeModel(store: store)
    try model.load()

    XCTAssertThrowsError(
      try model.addManualTarget(
        browserID: browser.id,
        profileIdentifier: nil,
        label: "No private capability",
        mode: .private
      )
    )
    XCTAssertEqual(model.config, config)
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
    let unavailablePrivate = RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: browser.bundleIdentifier,
        profileIdentifier: nil,
        mode: .private
      ),
      browserID: browser.id,
      label: "DuckDuckGo Private",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .private,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .unavailable
    )
    let unavailableConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [browser],
      targets: [normal, unavailablePrivate]
    )
    let unavailableModel = makeModel(store: AppModelTestConfigStoreStub(config: unavailableConfig))
    try unavailableModel.load()

    XCTAssertThrowsError(
      try unavailableModel.addManualTarget(
        browserID: browser.id,
        profileIdentifier: nil,
        label: "Unavailable private",
        mode: .private
      )
    )

    let availablePrivate = RouteTarget(
      id: unavailablePrivate.id,
      browserID: unavailablePrivate.applicationID,
      label: unavailablePrivate.label,
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .private,
      isEnabled: true,
      sortOrder: unavailablePrivate.sortOrder,
      origin: .detected,
      availability: .available
    )
    let availableConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [browser],
      targets: [normal, availablePrivate]
    )
    let availableModel = makeModel(store: AppModelTestConfigStoreStub(config: availableConfig))
    try availableModel.load()

    XCTAssertNoThrow(
      try availableModel.addManualTarget(
        browserID: browser.id,
        profileIdentifier: nil,
        label: "Available private",
        mode: .private
      )
    )
  }

  func testManualTargetRequiresKnownProfileIdentity() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    try model.load()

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

  func testTargetProfileEditUsesDetectedIdentityAndDisplayName() throws {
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
    let store = AppModelTestConfigStoreStub(config: config)
    let model = makeModel(store: store)
    try model.load()

    try model.setTargetProfile(id: manual.id, profileIdentifier: "Profile 2")

    let edited = try XCTUnwrap(model.targets.first { $0.id == manual.id })
    XCTAssertEqual(edited.profileIdentifier, "Profile 2")
    XCTAssertEqual(edited.profileDisplayName, "Personal")
    XCTAssertEqual(store.saved.last, model.config)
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
    try model.load()

    XCTAssertThrowsError(try model.setTargetProfile(id: manual.id, profileIdentifier: "Missing"))

    XCTAssertEqual(model.config, original)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testDetectedTargetProfileEditIsRejectedWithoutMutation() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.profileEditConfig)
    let model = makeModel(store: store)
    try model.load()
    let original = model.config

    XCTAssertThrowsError(try model.setTargetProfile(id: "work", profileIdentifier: "Profile 2"))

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
    let model = makeModel(store: store)
    try model.load()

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
    try model.load()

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
    try model.load()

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
    let unavailable = RouteTarget(
      id: "unavailable",
      browserID: AppModelTestFixtures.chrome.id,
      label: "Unavailable",
      profileIdentifier: "Missing",
      profileDisplayName: "Missing",
      mode: .normal,
      isEnabled: true,
      sortOrder: 4,
      origin: .detected,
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

  func testFirefoxManualCreationStoresMutableNameAndDurablePickerIdentitySeparately() throws {
    let path = URL(fileURLWithPath: "/profiles/one", isDirectory: true).standardizedFileURL
    let discovered = AppModelTestFixtures.discoveredFirefox(
      profiles: [
        DiscoveredProfile(
          identifier: FirefoxProfileIdentity.identifier(for: path),
          displayName: "Same Name",
          directoryURL: path,
          launchIdentifier: "Same Name"
        )
      ])
    let config = BrowserCatalog.reconcile(discovered: [discovered], with: .initial)
    let scan = BrowserScanResult(browsers: [discovered], profileAccessIssues: [])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: config),
      catalog: AppModelTestBrowserCatalogStub(
        scanResult: scan,
        reconciler: { BrowserCatalog.reconcile(discovered: scan.browsers, with: $0) }
      )
    )
    try model.load()

    let id = try model.addManualTarget(
      browserID: discovered.application.id,
      profileIdentifier: FirefoxProfileIdentity.identifier(for: path),
      label: "Pinned path",
      mode: .normal
    )

    let manual = try XCTUnwrap(model.targets.first { $0.id == id })
    XCTAssertEqual(manual.profileIdentifier, "Same Name")
    XCTAssertEqual(manual.profileIdentity, FirefoxProfileIdentity.identifier(for: path))
    XCTAssertEqual(manual.profileLaunchPath, path.path)
    XCTAssertEqual(manual.profileDisplayName, "Same Name")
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
    let scan = BrowserScanResult(browsers: [discovered], profileAccessIssues: [])
    let model = makeModel(
      store: store,
      catalog: AppModelTestBrowserCatalogStub(
        scanResult: scan,
        reconciler: { BrowserCatalog.reconcile(discovered: scan.browsers, with: $0) }
      ),
      targetSnapshot: snapshot
    )
    try model.load()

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
      let routing = AppModelTestRoutingSpy()
      let catalog = AppModelTestBrowserCatalogStub(
        discovered: [discovered],
        reconciler: { BrowserCatalog.reconcile(discovered: [discovered], with: $0) }
      )
      let model = makeModel(store: store, catalog: catalog, routing: routing)
      try model.load()

      let id = try model.addManualTarget(
        browserID: discovered.application.id,
        profileIdentifier: nil,
        label: "Browser Default",
        mode: .normal
      )
      try model.rescan()
      model.accept(url: URL(string: "https://example.com/route")!)

      XCTAssertEqual(
        try XCTUnwrap(model.targets.first { $0.id == id }).availability,
        .available,
        discovered.application.family.rawValue
      )
      XCTAssertEqual(routing.acceptedURLs.last, URL(string: "https://example.com/route")!)
    }
  }

  func testUnprofiledManualTargetCanBeAddedForSupportedChromiumBrowser() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    try model.load()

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

  func testManualTargetCanSwitchToUnprofiledBrowserLevelTarget() throws {
    let manual = RouteTarget(
      id: "manual-unprofile",
      browserID: AppModelTestFixtures.chrome.id,
      label: "Manual",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      mode: .normal,
      isEnabled: true,
      sortOrder: 50,
      origin: .manual,
      availability: .available
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: AppModelTestFixtures.editableConfig.browsers,
      targets: AppModelTestFixtures.editableConfig.targets + [manual]
    )
    let model = makeModel(store: AppModelTestConfigStoreStub(config: config))
    try model.load()

    try model.setTargetProfile(id: manual.id, profileIdentifier: nil)

    let updated = try XCTUnwrap(model.targets.first { $0.id == manual.id })
    XCTAssertNil(updated.profileIdentifier)
    XCTAssertNil(updated.profileDisplayName)
    XCTAssertNil(updated.profileIdentity)
  }

}
