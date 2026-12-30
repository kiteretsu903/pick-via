import Foundation
import XCTest

@testable import PickViaRuntime
@testable import PickViaCore

@MainActor
extension AppModelTests {
  func testRescanMailApplicationsDoesNotRescanOrChangeBrowserState() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig)
    let browserCatalog = AppModelTestBrowserCatalogStub()
    let routing = AppModelTestRoutingSpy()
    let mailCatalog = AppModelTestMailCatalogStub.authoritative([AppModelTestFixtures.appleMailDiscovery])
    let model = makeModel(
      store: store,
      catalog: browserCatalog,
      mailCatalog: mailCatalog,
      routing: routing
    )
    model.load()
    browserCatalog.resetScanCalls()
    mailCatalog.setScan(
      MailScanResult(applications: [AppModelTestFixtures.outlookDiscovery])
    )

    try model.rescanMailApplications()

    XCTAssertEqual(browserCatalog.scanResultCallCount, 0)
    XCTAssertEqual(routing.refreshCallCount, 1)
    XCTAssertEqual(
      model.targets.filter { $0.routeKind == .web },
      AppModelTestFixtures.webAndMailConfig.targets.filter { $0.routeKind == .web }
    )
    XCTAssertEqual(
      Set(model.mailTargets.map(\.id)),
      Set(["mailto|com.apple.mail", "mailto|com.microsoft.Outlook"])
    )
  }

  func testMailRescanPreservesBrowserMetadataForDualCapabilityApplication() throws {
    let originalApplication = RoutedApplication(
      id: AppModelTestFixtures.chrome.id,
      displayName: AppModelTestFixtures.chrome.displayName,
      bundleIdentifier: AppModelTestFixtures.chrome.bundleIdentifier,
      capabilities: [
        .browser(family: .chromium, isAvailable: true),
        .mail(isAvailable: true),
      ],
      applicationURL: AppModelTestFixtures.chrome.applicationURL,
      browserExecutableURL: AppModelTestFixtures.chrome.browserExecutableURL
    )
    let mailTarget = RouteTarget(
      id: RouteTarget.mailID(bundleIdentifier: originalApplication.bundleIdentifier),
      applicationID: originalApplication.id,
      label: "Chrome Mail",
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available,
      capability: .mail
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [originalApplication],
      targets: AppModelTestFixtures.editableConfig.targets + [mailTarget]
    )
    let mailCatalog = AppModelTestMailCatalogStub.authoritative([
      DiscoveredMailApplication(
        bundleIdentifier: originalApplication.bundleIdentifier,
        displayName: originalApplication.displayName,
        applicationURL: originalApplication.applicationURL
      )
    ])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: config),
      mailCatalog: mailCatalog
    )
    model.load()
    let browserBefore = try XCTUnwrap(model.browsers.first)
    let webTargetsBefore = model.targets.filter { $0.routeKind == .web }
    mailCatalog.setScan(
      MailScanResult(
        applications: [
          DiscoveredMailApplication(
            bundleIdentifier: originalApplication.bundleIdentifier,
            displayName: "Mail Discovery Alias",
            applicationURL: URL(fileURLWithPath: "/Applications/Mail Discovery Alias.app")
          )
        ]
      )
    )

    try model.rescanMailApplications()

    XCTAssertEqual(try XCTUnwrap(model.browsers.first), browserBefore)
    XCTAssertEqual(
      model.targets.filter { $0.routeKind == .web },
      webTargetsBefore
    )
  }

  func testMailTargetCanBeRenamedAndEnabledWithoutLosingCapability() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig)
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: store,
      mailCatalog: .passthrough,
      targetSnapshot: snapshot
    )
    model.load()

    try model.setMailTargetEnabled(id: AppModelTestFixtures.appleMailTarget.id, isEnabled: false)
    XCTAssertTrue(snapshot.availableSnapshot(for: .mail).targets.isEmpty)
    try model.setMailTargetEnabled(id: AppModelTestFixtures.appleMailTarget.id, isEnabled: true)
    try model.renameTarget(id: AppModelTestFixtures.appleMailTarget.id, label: "Personal Mail")

    let edited = try XCTUnwrap(
      model.mailTargets.first { $0.id == AppModelTestFixtures.appleMailTarget.id }
    )
    XCTAssertTrue(edited.isEnabled)
    XCTAssertEqual(edited.label, "Personal Mail")
    XCTAssertEqual(edited.capability, .mail)
    XCTAssertEqual(
      snapshot.availableSnapshot(for: .mail).targets.first {
        $0.id == AppModelTestFixtures.appleMailTarget.id
      },
      edited
    )
    XCTAssertNil(model.mailErrorMessage)
    XCTAssertEqual(store.saved.last, model.config)
  }

  func testMailEditingRejectsWebTargetsAndBrowserEditingRejectsMailTargets() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig)
    let model = makeModel(store: store, mailCatalog: .passthrough)
    model.load()
    let before = model.config

    XCTAssertThrowsError(
      try model.setMailTargetEnabled(id: AppModelTestFixtures.editableConfig.targets[0].id, isEnabled: false)
    )
    XCTAssertThrowsError(
      try model.setTargetMode(id: AppModelTestFixtures.appleMailTarget.id, mode: .private)
    )
    XCTAssertThrowsError(
      try model.setTargetProfile(
        id: AppModelTestFixtures.appleMailTarget.id,
        profileIdentifier: nil
      )
    )

    XCTAssertEqual(model.config, before)
  }

  func testMoveMailTargetsReordersOnlyMailAndPreservesWebSortOrders() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndTwoMailConfig)
    let model = makeModel(store: store, mailCatalog: .passthrough)
    model.load()
    let webSortOrders = Dictionary(
      uniqueKeysWithValues: model.targets
        .filter { $0.routeKind == .web }
        .map { ($0.id, $0.sortOrder) }
    )

    try model.moveMailTargets(fromOffsets: IndexSet(integer: 0), toOffset: 2)

    XCTAssertEqual(
      model.mailTargets.map(\.id),
      [AppModelTestFixtures.outlookTarget.id, AppModelTestFixtures.appleMailTarget.id]
    )
    XCTAssertEqual(model.mailTargets.map(\.sortOrder), [0, 1])
    XCTAssertEqual(
      Dictionary(
        uniqueKeysWithValues: model.targets
          .filter { $0.routeKind == .web }
          .map { ($0.id, $0.sortOrder) }
      ),
      webSortOrders
    )
    XCTAssertEqual(store.saved.last, model.config)
  }

  func testMailEditSaveFailureLeavesModelAndPublishedSnapshotUnchanged() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig)
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: store,
      mailCatalog: .passthrough,
      targetSnapshot: snapshot
    )
    model.load()
    let before = model.config
    let publishedBefore = snapshot.availableSnapshot(for: .mail)
    store.saveError = AppModelTestTestError.denied

    XCTAssertThrowsError(
      try model.setMailTargetEnabled(id: AppModelTestFixtures.appleMailTarget.id, isEnabled: false)
    )

    XCTAssertEqual(model.config, before)
    XCTAssertEqual(snapshot.availableSnapshot(for: .mail), publishedBefore)
  }

}
