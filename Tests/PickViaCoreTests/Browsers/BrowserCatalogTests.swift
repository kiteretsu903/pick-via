import Foundation
import Testing

@testable import PickViaCore

struct BrowserCatalogTests {
  @Test func savedFolderAccessStaysWithTheSelectedBrowserAndOriginalDirectory() throws {
    let suite = "PickViaTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try fm.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: home) }
    let folders = ProfileFolderAccess(defaults: defaults, owner: .settings, home: home)
    let chrome = "com.google.Chrome"
    let edge = "com.microsoft.edgemac"
    let root = try #require(folders.folder(for: chrome))
    let other = try #require(folders.folder(for: edge))
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    try fm.createDirectory(at: other, withIntermediateDirectories: true)
    #expect(folders.folder(for: "com.apple.Safari") == nil)
    let bookmark = try #require(try folders.bookmark(for: root, id: chrome))
    folders.save(bookmark, for: chrome)
    #expect(try folders.bookmark(for: other, id: chrome) == nil)
    #expect(try folders.bookmark(for: root.deletingLastPathComponent(), id: chrome) == nil)

    let reopened = ProfileFolderAccess(defaults: try #require(UserDefaults(suiteName: suite)), owner: .settings, home: home)
    #expect(!reopened.hasBookmark(for: edge))
    let access = try #require(reopened.startAccess(for: chrome))
    #expect(access.standardizedFileURL.path == root.standardizedFileURL.path)
    access.stopAccessingSecurityScopedResource()

    let resident = ProfileFolderAccess(defaults: defaults, owner: .resident, home: home)
    #expect(!resident.hasBookmark(for: chrome))
    let transfer = try root.bookmarkData(options: [])
    #expect(throws: CocoaError.self) { try resident.receive(transfer, for: edge) }
    #expect(!resident.hasBookmark(for: edge))
    try resident.receive(transfer, for: chrome)
    let received = try #require(resident.startAccess(for: chrome))
    received.stopAccessingSecurityScopedResource()
    resident.forget(chrome)
    #expect(reopened.hasBookmark(for: chrome))
    try fm.moveItem(at: root, to: home.appending(path: "moved"))
    try fm.createSymbolicLink(at: root, withDestinationURL: other)
    #expect(try reopened.bookmark(for: root, id: chrome) == nil)
    #expect(reopened.startAccess(for: chrome) == nil)
    reopened.forget(chrome)
    #expect(!folders.hasBookmark(for: chrome))
  }

  @Test func staleBookmarksFollowAMovedHomeOnlyToTheExpectedProfileFolder() throws {
    let suite = "PickViaTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fm = FileManager.default
    let temp = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let oldHome = temp.appending(path: "old", directoryHint: .isDirectory)
    let home = temp.appending(path: "new", directoryHint: .isDirectory)
    try fm.createDirectory(at: oldHome, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: temp) }
    let chrome = "com.google.Chrome"
    let original = ProfileFolderAccess(defaults: defaults, owner: .settings, home: oldHome)
    let root = try #require(original.folder(for: chrome))
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    original.save(try #require(try original.bookmark(for: root, id: chrome)), for: chrome)
    let transfer = try root.bookmarkData(options: [])
    try fm.moveItem(at: oldHome, to: home)

    let settings = ProfileFolderAccess(defaults: defaults, owner: .settings, home: home)
    let access = try #require(settings.startAccess(for: chrome))
    #expect(access.standardizedFileURL.path == settings.folder(for: chrome)?.path)
    access.stopAccessingSecurityScopedResource()
    let refreshed = try #require(defaults.data(forKey: "profileFolderBookmark.settings." + chrome))
    var stale = false
    _ = try URL(resolvingBookmarkData: refreshed, options: [.withSecurityScope, .withoutUI, .withoutMounting],
      relativeTo: nil, bookmarkDataIsStale: &stale)
    #expect(!stale)

    let resident = ProfileFolderAccess(defaults: defaults, owner: .resident, home: home)
    #expect(throws: CocoaError.self) { try resident.receive(transfer, for: "com.microsoft.edgemac") }
    try resident.receive(transfer, for: chrome)
    let received = try #require(resident.startAccess(for: chrome))
    received.stopAccessingSecurityScopedResource()
  }

  @Test func fileProfileDiscoveryWaitsForEachBrowserBeforeReadingItsFirstFile() throws {
    let home = URL(filePath: "/synthetic/home", directoryHint: .isDirectory)
    let chrome = "com.google.Chrome"
    let firefox = "org.mozilla.firefox"
    let edge = "com.microsoft.edgemac"
    let apps = [chrome, firefox, edge]
    let locator = StubApplicationLocator(applications: Dictionary(uniqueKeysWithValues: apps.map {
      ($0, URL(filePath: "/synthetic/\($0).app"))
    }))
    let marker = home.appending(path: "Library/Application Support/Google/Chrome/Local State")
    let files = DiscoveryFileSystem(files: [:], readErrors: [marker: CocoaError(.fileReadNoPermission)])
    let catalog = BrowserCatalog(
      applicationLocator: locator, fileSystem: files, homeDirectory: home,
      shouldReadProfileFiles: { _ in false })
    let scan = catalog.scanResult()
    #expect(scan.browsers.count == 3)
    #expect(scan.browsers.allSatisfy { $0.metadataStatus == .notRequested })
    for id in apps { #expect(catalog.scanResult(for: id)?.metadataStatus == .notRequested) }
    #expect(files.readURLs.isEmpty)
    let config = catalog.reconcile(discovered: scan.browsers, with: .initial)
    #expect(Set(config.targets.filter { $0.isEnabled && $0.mode == .normal }.map(\.applicationID)) == Set(apps))

    let optedIn = BrowserCatalog(
      applicationLocator: locator, fileSystem: files, homeDirectory: home,
      shouldReadProfileFiles: { $0 == chrome })
    let updated = optedIn.scanResult()
    #expect(updated.browsers.filter { $0.metadataStatus == .accessDenied }.map(\.application.id) == [chrome])
    #expect(files.readURLs == [marker])
  }

  @Test func detectedSafariRescanPreservesCustomization() throws {
    let descriptor = try #require(BrowserDescriptor.descriptor(forBundleIdentifier: "com.apple.Safari"))
    let app = RoutedApplication(id: descriptor.bundleIdentifier, family: .safari, displayName: "Safari",
      bundleIdentifier: descriptor.bundleIdentifier, applicationURL: URL(filePath: "/Applications/Safari.app"),
      executableURL: nil, isAvailable: true)
    let original = RouteTarget(id: "com.apple.Safari||normal", browserID: app.id, label: "My Safari",
      profileIdentifier: nil, profileDisplayName: nil, mode: .normal, isEnabled: false, sortOrder: 9,
      origin: .detected, availability: .available)
    let result = BrowserCatalog.reconcile(discovered: [DiscoveredBrowser(application: app, profiles: [])],
      with: PickViaConfig(schemaVersion: PickViaConfig.currentSchemaVersion, applications: [app], targets: [original]))
    #expect(result.targets == [original])
  }

  @Test func validatedAndMigratedPreservesOpaqueFirefoxIdentityWithoutPersistingLaunchPath() throws {
    let directory = URL(filePath: "/synthetic/profile", directoryHint: .isDirectory)
    let browser = firefox(profilePath: directory, profileName: "Work")
    let profile = try #require(browser.profiles.first)
    let original = RouteTarget(id: BrowserCatalog.targetID(bundleIdentifier: browser.application.id,
      profileIdentifier: profile.identifier, mode: .normal), browserID: browser.application.id, label: "Work",
      profileIdentifier: profile.launchIdentifier, profileDisplayName: profile.displayName,
      profileIdentity: profile.identifier, profileLaunchPath: directory.path, mode: .normal,
      isEnabled: true, sortOrder: 2, origin: .detected, availability: .available)
    let migrated = try PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion, applications: [browser.application], targets: [original]
    ).validatedAndMigrated()
    let retained = try #require(migrated.targets.first)
    #expect(retained.id == original.id)
    #expect(retained.profileIdentity == original.profileIdentity)
    let encoded = String(decoding: try JSONEncoder().encode(migrated), as: UTF8.self)
    #expect(!encoded.contains(directory.path))
  }



  @Test func firefoxEditionsKeepExcludedTargetsUnavailable() throws {
    let descriptors = BrowserDescriptor.supported.filter {
      $0.profileStrategy == .firefox(root: "Library/Application Support/Firefox")
    }
    let root = URL(fileURLWithPath: "/home/Library/Application Support/Firefox", isDirectory: true)
    var files: [URL: Data] = [:]
    var apps: [String: URL] = [:]
    var ini = ""
    for (index, descriptor) in descriptors.enumerated() {
      let app = URL(
        fileURLWithPath: "/Applications/\(descriptor.displayName).app", isDirectory: true)
      apps[descriptor.bundleIdentifier] = app
      files[app.appending(path: "Contents/Info.plist")] = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": descriptor.bundleIdentifier],
        format: .xml, options: 0
      )
      // Deliberately identical, renamed profile labels: names cannot identify editions.
      ini += "[Profile\(index)]\nName=Work\nIsRelative=1\nPath=Profiles/p\(index)\n"
      files[root.appending(path: "Profiles/p\(index)/compatibility.ini")] = Data(
        "[Compatibility]\nLastPlatformDir=\(app.path)/Contents/Resources\n".utf8)
    }
    files[root.appending(path: "profiles.ini")] = Data(ini.utf8)
    let locator = StubApplicationLocator(applications: apps)
    let catalog = BrowserCatalog(
      descriptors: descriptors, applicationLocator: locator,
      fileSystem: DiscoveryFileSystem(files: files), homeDirectory: URL(fileURLWithPath: "/home"))
    let discovered = catalog.scanResult().browsers
    #expect(discovered.count == 3)
    for (index, browser) in discovered.enumerated() {
      #expect(browser.profiles.count == 1)
      #expect(browser.profiles.first?.directoryURL?.lastPathComponent == "p\(index)")
    }
    let oldCatalog = BrowserCatalog(
      descriptors: descriptors, applicationLocator: locator,
      fileSystem: DiscoveryFileSystem(files: [root.appending(path: "profiles.ini"): Data(ini.utf8)]
      ),
      homeDirectory: URL(fileURLWithPath: "/home"))
    let old = oldCatalog.reconcile(
      discovered: oldCatalog.scanResult().browsers,
      with: PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion, applications: [], targets: []))
    #expect(old.targets.filter { $0.profileIdentifier != nil }.count == 15)
    let updated = catalog.reconcile(discovered: discovered, with: old)
    #expect(updated.targets.filter { $0.profileIdentifier != nil && $0.availability == .available }.count == 5)
    #expect(updated.targets.filter { $0.profileIdentifier != nil && $0.availability == .unavailable }.count == 10)
    #expect(updated.targets.filter { $0.profileIdentifier == nil }.count == 6)
    #expect(Set(old.targets.map(\.id)).isSubset(of: Set(updated.targets.map(\.id))))
  }

  @Test func supportedDescriptorsContainExactlyTheApprovedBrowsers() {
    #expect(
      BrowserDescriptor.supported.map(\.displayName) == [
        "Safari",
        "Safari Technology Preview",
        "DuckDuckGo",
        "Google Chrome",
        "Google Chrome Beta",
        "Google Chrome Dev",
        "Google Chrome Canary",
        "Chromium",
        "Helium",
        "Microsoft Edge",
        "Microsoft Edge Beta",
        "Microsoft Edge Dev",
        "Microsoft Edge Canary",
        "Brave Browser",
        "Brave Beta",
        "Brave Nightly",
        "Brave Origin",
        "Brave Origin Beta",
        "Brave Origin Nightly",
        "Comet",
        "Vivaldi",
        "Vivaldi Snapshot",
        "Firefox",
        "Firefox Developer Edition",
        "Firefox Nightly",
        "Zen Browser",
        "Opera",
        "Arc",
        "Orion",
      ])
    #expect(
      BrowserDescriptor.supported.map(\.bundleIdentifier) == [
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
        "com.duckduckgo.macos.browser",
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.dev",
        "com.google.Chrome.canary",
        "org.chromium.Chromium",
        "net.imput.helium",
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.Beta",
        "com.microsoft.edgemac.Dev",
        "com.microsoft.edgemac.Canary",
        "com.brave.Browser",
        "com.brave.Browser.beta",
        "com.brave.Browser.nightly",
        "com.brave.Browser.origin",
        "com.brave.Browser.origin.beta",
        "com.brave.Browser.origin.nightly",
        "ai.perplexity.comet",
        "com.vivaldi.Vivaldi",
        "com.vivaldi.Vivaldi.snapshot",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "app.zen-browser.zen",
        "com.operasoftware.Opera",
        "company.thebrowser.Browser",
        "com.kagi.kagimacOS",
      ])
  }

  @Test func zenRejectsAnAbsoluteProfileLastUsedByAnUninstalledBrowser() throws {
    let zenID = "app.zen-browser.zen"
    let descriptor = try #require(BrowserDescriptor.descriptor(forBundleIdentifier: zenID))
    let app = URL(fileURLWithPath: "/Applications/Zen.app", isDirectory: true)
    let root = URL(fileURLWithPath: "/home/Library/Application Support/zen", isDirectory: true)
    let files: [URL: Data] = [
      root.appending(path: "profiles.ini"): Data("""
        [Profile0]
        Name=Former Firefox
        IsRelative=0
        Path=/home/Library/Application Support/Firefox/Profiles/work

        [Profile1]
        Name=External Zen
        IsRelative=0
        Path=/elsewhere/zen-profile

        [Profile2]
        Name=New Zen
        IsRelative=1
        Path=Profiles/new
        """.utf8),
      URL(fileURLWithPath: "/home/Library/Application Support/Firefox/Profiles/work/compatibility.ini"):
        Data("[Compatibility]\nLastPlatformDir=/Applications/Firefox.app/Contents/Resources\n".utf8),
      URL(fileURLWithPath: "/Applications/Firefox.app/Contents/Info.plist"):
        try PropertyListSerialization.data(
          fromPropertyList: ["CFBundleIdentifier": "org.mozilla.firefox"],
          format: .xml, options: 0
        ),
      URL(fileURLWithPath: "/elsewhere/zen-profile/compatibility.ini"):
        Data("[Compatibility]\nLastPlatformDir=/Applications/Zen.app/Contents/Resources\n".utf8),
      URL(fileURLWithPath: "/Applications/Zen.app/Contents/Info.plist"):
        try PropertyListSerialization.data(
          fromPropertyList: ["CFBundleIdentifier": zenID],
          format: .xml, options: 0
        ),
    ]
    let catalog = BrowserCatalog(
      descriptors: [descriptor], applicationLocator: StubApplicationLocator(applications: [zenID: app]),
      fileSystem: DiscoveryFileSystem(files: files), homeDirectory: URL(fileURLWithPath: "/home"))
    let zen = try #require(catalog.scanResult().browsers.first)
    #expect(Set(zen.profiles.map(\.displayName)) == ["External Zen", "New Zen"])
    #expect(zen.profilesUsedByOtherEditions.map(\.displayName) == ["Former Firefox"])
  }

  @Test func firefoxKeepsProfileWhenCompatibilityPointsToRenamedOrMissingCopy() throws {
    let firefoxID = "org.mozilla.firefox"
    let descriptor = try #require(BrowserDescriptor.descriptor(forBundleIdentifier: firefoxID))
    let app = URL(fileURLWithPath: "/Applications/Firefox Renamed.app", isDirectory: true)
    let root = URL(fileURLWithPath: "/home/Library/Application Support/Firefox", isDirectory: true)
    let files: [URL: Data] = [
      root.appending(path: "profiles.ini"): Data("""
        [Profile0]
        Name=Work
        IsRelative=1
        Path=Profiles/work
        """.utf8),
      root.appending(path: "Profiles/work/compatibility.ini"):
        Data("[Compatibility]\nLastPlatformDir=/Applications/Missing Old Firefox.app/Contents/Resources\n".utf8),
    ]
    let catalog = BrowserCatalog(
      descriptors: [descriptor], applicationLocator: StubApplicationLocator(applications: [firefoxID: app]),
      fileSystem: DiscoveryFileSystem(files: files), homeDirectory: URL(fileURLWithPath: "/home"))
    let browser = try #require(catalog.scanResult().browsers.first)
    #expect(browser.profiles.map(\.displayName) == ["Work"])
    #expect(browser.profilesUsedByOtherEditions.isEmpty)
  }

  @Test func persistedChromiumProfileWithoutDiscoveryCannotFallBackToAnotherRoot() throws {
    let browser = "net.imput.helium"
    let application = RoutedApplication(
      id: browser, displayName: "Helium", bundleIdentifier: browser,
      capabilities: [.browser(family: .chromium, isAvailable: true)],
      applicationURL: URL(fileURLWithPath: "/Applications/Helium.app"))
    let base = RouteTarget(
      id: "\(browser)||normal", browserID: browser, label: "Helium",
      profileIdentifier: nil, profileDisplayName: nil, mode: .normal,
      isEnabled: true, sortOrder: 0, origin: .detected, availability: .available)
    let profile = RouteTarget(
      id: "\(browser)|Profile 1|normal", browserID: browser, label: "Work",
      profileIdentifier: "Profile 1", profileDisplayName: "Work", profileIdentity: "Profile 1",
      profileLaunchPath: "/another/Helium/Profiles/Profile 1", mode: .normal,
      isEnabled: true, sortOrder: 1, origin: .detected, availability: .available)
    let source = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion, applications: [application], targets: [base, profile])
    let persisted = try JSONDecoder().decode(PickViaConfig.self, from: JSONEncoder().encode(source))
    let launcher = BrowserLauncher(trustedApplicationResolver: StubApplicationLocator(applications: [
      browser: application.applicationURL
    ]), processRunner: SystemProcessRunner(), workspace: SystemWorkspace(),
      executableValidator: FoundationExecutableValidator(), duckDuckGoRouter: UnusedCatalogDuckDuckGoRouter())
    let loaded = try #require(persisted.applications.first)
    let unresolved = try #require(persisted.targets.last)
    let link = try #require(URL(string: "https://example.invalid"))
    #expect(throws: BrowserLauncher.selectedInstallationChanged) {
      try launcher.makePlan(url: link, application: loaded, target: base)
    }
    #expect(try launcher.makePlan(url: link, application: application, target: base).action
      == .workspace(application: application.applicationURL, url: link))
    #expect(unresolved.profileLaunchPath == nil)
    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(url: link, application: application, target: unresolved)
    }
  }

  @Test(arguments: failClosedBrowserExpectations)
  func newFamiliesDiscoverOnlyOneNormalBrowserLevelTarget(
    _ expectation: FailClosedBrowserExpectation
  ) throws {
    let descriptor = try #require(
      BrowserDescriptor.descriptor(forBundleIdentifier: expectation.bundleIdentifier)
    )
    let applicationURL = URL(
      fileURLWithPath: "/Applications/\(expectation.displayName).app",
      isDirectory: true
    )
    let fileSystem = DiscoveryFileSystem(files: [:])
    let catalog = BrowserCatalog(
      descriptors: [descriptor],
      applicationLocator: StubApplicationLocator(applications: [
        expectation.bundleIdentifier: applicationURL
      ]),
      fileSystem: fileSystem
    )

    let browser = try #require(catalog.scanResult().browsers.first)
    let reconciled = BrowserCatalog.reconcile(discovered: [browser], with: .initial)
    let target = try #require(reconciled.targets.first)

    #expect(browser.application.family == expectation.family)
    #expect(browser.metadataStatus == .notApplicable)
    #expect(browser.profiles.isEmpty)
    #expect(!browser.privateModeIsAvailable)
    #expect(fileSystem.readURLs.isEmpty)
    #expect(reconciled.targets.count == 1)
    #expect(target.id == "\(expectation.bundleIdentifier)||normal")
    #expect(target.profileIdentifier == nil)
    #expect(target.profileDisplayName == nil)
    #expect(target.profileIdentity == nil)
    #expect(target.profileLaunchPath == nil)
    #expect(target.mode == .normal)
    #expect(target.availability == .available)
  }

  @Test(arguments: failClosedBrowserExpectations)
  func newFamilyDisappearancePreservesCustomizationAndMarksTargetUnavailable(
    _ expectation: FailClosedBrowserExpectation
  ) throws {
    let browser = failClosedBrowser(expectation)
    let initial = BrowserCatalog.reconcile(discovered: [browser], with: .initial)
    let generated = try #require(initial.targets.first)
    let customized = copy(generated, label: "Pinned Browser", enabled: false, sortOrder: 41)
    let config = PickViaConfig(
      schemaVersion: initial.schemaVersion,
      applications: initial.browsers,
      targets: [customized]
    )

    let result = BrowserCatalog.reconcile(discovered: [], with: config)
    let target = try #require(result.targets.first)

    #expect(result.browsers.first?.isAvailable == false)
    #expect(target.id == customized.id)
    #expect(target.applicationID == expectation.bundleIdentifier)
    #expect(target.label == "Pinned Browser")
    #expect(!target.isEnabled)
    #expect(target.sortOrder == 41)
    #expect(target.mode == .normal)
    #expect(target.availability == .unavailable)
  }

  @Test(arguments: failClosedBrowserExpectations)
  func newFamilyCanonicalNormalIDStillMergesValidNormalTarget(
    _ expectation: FailClosedBrowserExpectation
  ) throws {
    let browser = failClosedBrowser(expectation)
    let initial = BrowserCatalog.reconcile(discovered: [browser], with: .initial)
    let generated = try #require(initial.targets.first)
    let customized = copy(generated, label: "Valid Normal", enabled: false, sortOrder: 63)
    let unavailable = BrowserCatalog.reconcile(
      discovered: [],
      with: PickViaConfig(
        schemaVersion: initial.schemaVersion,
        applications: initial.browsers,
        targets: [customized]
      )
    )

    let result = BrowserCatalog.reconcile(discovered: [browser], with: unavailable)
    let target = try #require(result.targets.first)

    #expect(result.targets.count == 1)
    #expect(target.id == generated.id)
    #expect(target.applicationID == expectation.bundleIdentifier)
    #expect(target.label == "Valid Normal")
    #expect(!target.isEnabled)
    #expect(target.sortOrder == 63)
    #expect(target.origin == .detected)
    #expect(target.mode == .normal)
    #expect(target.availability == .available)
  }

  @Test func duckDuckGoDescriptorHasNoProfileOrExecutablePaths() throws {
    let descriptor = try #require(
      BrowserDescriptor.descriptor(
        forBundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier))

    #expect(descriptor.family == .duckDuckGo)
    #expect(descriptor.displayName == "DuckDuckGo")
    #expect(descriptor.profileRoot == nil)
    #expect(descriptor.executableRelativePath == nil)
  }

  @Test func fireCompatibleDuckDuckGoDiscoveryCreatesEnabledNormalAndFireTargets() throws {
    let applicationURL = URL(fileURLWithPath: "/Applications/DuckDuckGo.app", isDirectory: true)
    let fileSystem = DiscoveryFileSystem(files: [:])
    let catalog = duckDuckGoCatalog(
      applicationURL: applicationURL,
      compatibility: .fire,
      fileSystem: fileSystem
    )

    let browser = try #require(catalog.scanResult().browsers.first)
    let reconciled = BrowserCatalog.reconcile(discovered: [browser], with: .initial)

    #expect(browser.metadataStatus == .notApplicable)
    #expect(browser.profiles.isEmpty)
    #expect(browser.privateModeIsAvailable)
    #expect(fileSystem.readURLs.isEmpty)
    #expect(reconciled.targets.map(\.label) == ["DuckDuckGo", "DuckDuckGo Private"])
    #expect(reconciled.targets.map(\.mode) == [.normal, .private])
    #expect(reconciled.targets.allSatisfy { $0.isEnabled })
    #expect(reconciled.targets.allSatisfy { $0.availability == .available })
  }

  @Test func ordinaryOnlyDuckDuckGoDiscoveryCreatesOnlyNormalTarget() throws {
    let catalog = duckDuckGoCatalog(
      applicationURL: URL(fileURLWithPath: "/Applications/DuckDuckGo.app", isDirectory: true),
      compatibility: .ordinaryOnly
    )

    let browser = try #require(catalog.scanResult().browsers.first)
    let reconciled = BrowserCatalog.reconcile(discovered: [browser], with: .initial)

    #expect(!browser.privateModeIsAvailable)
    #expect(reconciled.targets.map(\.label) == ["DuckDuckGo"])
    #expect(reconciled.targets.map(\.mode) == [.normal])
  }


  @Test func duckDuckGoRescanPreservesCustomPrivateLabel() throws {
    let browser = duckDuckGoBrowser(privateModeIsAvailable: true)
    let initial = BrowserCatalog.reconcile(discovered: [browser], with: .initial)
    let privateID = BrowserCatalog.targetID(
      bundleIdentifier: browser.application.bundleIdentifier,
      profileIdentifier: nil,
      mode: .private
    )
    let customizedTargets = initial.targets.map { target in
      target.id == privateID
        ? copy(
          target,
          label: "My Duck Browser",
          enabled: target.isEnabled,
          sortOrder: target.sortOrder
        )
        : target
    }

    let result = BrowserCatalog.reconcile(
      discovered: [browser],
      with: PickViaConfig(
        schemaVersion: initial.schemaVersion,
        applications: initial.browsers,
        targets: customizedTargets
      )
    )

    #expect(result.targets.first { $0.id == privateID }?.label == "My Duck Browser")
  }

  @Test func unknownPrivateCompatibilityStillDiscoversOrdinaryDuckDuckGo() throws {
    let catalog = duckDuckGoCatalog(
      applicationURL: URL(fileURLWithPath: "/Applications/DuckDuckGo.app", isDirectory: true),
      compatibility: .unsupported
    )

    let browser = try #require(catalog.scanResult().browsers.first)
    #expect(!browser.privateModeIsAvailable)
  }

  @Test func ordinaryOnlyDuckDuckGoRescanPreservesButDisablesFireCustomization() throws {
    let fire = duckDuckGoBrowser(privateModeIsAvailable: true)
    let initiallyReconciled = BrowserCatalog.reconcile(discovered: [fire], with: .initial)
    let fireID = BrowserCatalog.targetID(
      bundleIdentifier: fire.application.bundleIdentifier,
      profileIdentifier: nil,
      mode: .private
    )
    let customized = initiallyReconciled.targets.map { target in
      target.id == fireID
        ? copy(target, label: "My Fire", enabled: false, sortOrder: 23)
        : target
    }
    let ordinaryOnly = duckDuckGoBrowser(privateModeIsAvailable: false)

    let result = BrowserCatalog.reconcile(
      discovered: [ordinaryOnly],
      with: PickViaConfig(
        schemaVersion: initiallyReconciled.schemaVersion,
        applications: initiallyReconciled.browsers,
        targets: customized
      )
    )
    let persistedFire = try #require(result.targets.first { $0.id == fireID })

    #expect(persistedFire.label == "My Fire")
    #expect(!persistedFire.isEnabled)
    #expect(persistedFire.sortOrder == 23)
    #expect(persistedFire.mode == .private)
    #expect(persistedFire.availability == .unavailable)
    #expect(!result.targets.contains { $0.mode == .normal && $0.label == "My Fire" })
  }

  @Test func fireCompatibleDuckDuckGoRescanReenablesCanonicalTargetWithoutDuplication() throws {
    let ordinaryOnly = duckDuckGoBrowser(privateModeIsAvailable: false)
    let fire = duckDuckGoBrowser(privateModeIsAvailable: true)
    let fireID = BrowserCatalog.targetID(
      bundleIdentifier: fire.application.bundleIdentifier,
      profileIdentifier: nil,
      mode: .private
    )
    let persistedFire = RouteTarget(
      id: fireID,
      browserID: fire.application.id,
      label: "My Fire",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .private,
      isEnabled: false,
      sortOrder: 23,
      origin: .detected,
      availability: .unavailable
    )
    let unavailable = BrowserCatalog.reconcile(
      discovered: [ordinaryOnly],
      with: PickViaConfig(schemaVersion: PickViaConfig.currentSchemaVersion, applications: [fire.application], targets: [persistedFire])
    )

    let result = BrowserCatalog.reconcile(discovered: [fire], with: unavailable)
    let restored = try #require(result.targets.first { $0.id == fireID })

    #expect(result.targets.filter { $0.id == fireID }.count == 1)
    #expect(restored.label == "My Fire")
    #expect(!restored.isEnabled)
    #expect(restored.sortOrder == 23)
    #expect(restored.availability == .available)
  }

  @Test func chromeBetaDescriptorUsesCanonicalMacMetadata() throws {
    let descriptor = try #require(
      BrowserDescriptor.descriptor(forBundleIdentifier: "com.google.Chrome.beta"))

    #expect(descriptor.family == .chromium)
    #expect(descriptor.displayName == "Google Chrome Beta")
    #expect(descriptor.profileRoot == "Library/Application Support/Google/Chrome Beta")
    #expect(descriptor.executableRelativePath == "Contents/MacOS/Google Chrome Beta")
  }

  @Test func chromeBetaDiscoveryReadsItsOwnLocalState() throws {
    let betaDescriptor = try #require(
      BrowserDescriptor.descriptor(forBundleIdentifier: "com.google.Chrome.beta"))
    let betaApplicationURL = URL(
      fileURLWithPath: "/Applications/Google Chrome Beta.app", isDirectory: true)
    let betaLocalStateURL = URL(
      fileURLWithPath: "/home/Library/Application Support/Google/Chrome Beta/Local State")
    let locator = StubApplicationLocator(applications: [
      "com.google.Chrome.beta": betaApplicationURL
    ])
    let fileSystem = DiscoveryFileSystem(files: [
      betaLocalStateURL: try fixtureData("chromium-local-state.json")
    ])
    let catalog = BrowserCatalog(
      descriptors: [betaDescriptor],
      applicationLocator: locator,
      fileSystem: fileSystem,
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let browser = try #require(catalog.scanResult().browsers.first)

    #expect(browser.application.bundleIdentifier == "com.google.Chrome.beta")
    #expect(browser.application.displayName == "Google Chrome Beta")
    #expect(browser.profiles.map(\.identifier) == ["Default", "Profile 1"])
    #expect(locator.requestedBundleIdentifiers == ["com.google.Chrome.beta"])
    #expect(fileSystem.readURLs == [betaLocalStateURL])
  }

  @Test(arguments: profileEditionExpectations)
  func profileEditionDiscoveryReadsOnlyItsDeclaredMetadataRoot(
    _ expectation: ProfileEditionExpectation
  ) throws {
    let descriptor = try #require(
      BrowserDescriptor.descriptor(forBundleIdentifier: expectation.bundleIdentifier)
    )
    let applicationURL = URL(
      fileURLWithPath: "/Applications/\(expectation.applicationName).app",
      isDirectory: true
    )
    let markerURL = URL(fileURLWithPath: "/home", isDirectory: true)
      .appending(path: expectation.profileRoot, directoryHint: .isDirectory)
      .appending(path: expectation.requiredMarker)
    let fileSystem = DiscoveryFileSystem(files: [
      markerURL: try fixtureData(expectation.fixtureName)
    ])
    let catalog = BrowserCatalog(
      descriptors: [descriptor],
      applicationLocator: StubApplicationLocator(applications: [
        expectation.bundleIdentifier: applicationURL
      ]),
      fileSystem: fileSystem,
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let browser = try #require(catalog.scanResult().browsers.first)

    #expect(browser.application.id == expectation.bundleIdentifier)
    #expect(browser.application.bundleIdentifier == expectation.bundleIdentifier)
    #expect(browser.application.family == expectation.family)
    #expect(browser.metadataStatus == .loaded)
    #expect(!browser.profiles.isEmpty)
    #expect(fileSystem.readURLs == [markerURL])
  }

  @Test func missingChannelMetadataNeverFallsBackToStableMetadata() throws {
    let descriptor = try #require(
      BrowserDescriptor.descriptor(forBundleIdentifier: "com.google.Chrome.dev")
    )
    let stableMarker = URL(
      fileURLWithPath: "/home/Library/Application Support/Google/Chrome/Local State"
    )
    let devMarker = URL(
      fileURLWithPath: "/home/Library/Application Support/Google/Chrome Dev/Local State"
    )
    let fileSystem = DiscoveryFileSystem(files: [
      stableMarker: try fixtureData("chromium-local-state.json")
    ])
    let catalog = BrowserCatalog(
      descriptors: [descriptor],
      applicationLocator: StubApplicationLocator(applications: [
        "com.google.Chrome.dev": URL(
          fileURLWithPath: "/Applications/Google Chrome Dev.app", isDirectory: true)
      ]),
      fileSystem: fileSystem,
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let browser = try #require(catalog.scanResult().browsers.first)

    #expect(browser.application.bundleIdentifier == "com.google.Chrome.dev")
    #expect(browser.metadataStatus == .metadataAbsent)
    #expect(browser.profiles.isEmpty)
    #expect(fileSystem.readURLs == [devMarker])
    #expect(!fileSystem.readURLs.contains(stableMarker))
  }

  @Test func injectedDescriptorCapabilitiesTravelFromScanThroughReconciliation() throws {
    let descriptor = BrowserDescriptor(
      bundleIdentifier: "com.example.chromium-profile-strategy",
      family: .firefox,
      displayName: "Chromium Strategy",
      profileStrategy: .chromium(root: "Library/Application Support/Chromium Strategy"),
      launchStrategy: .chromium(
        executableRelativePath: "Contents/MacOS/Chromium Strategy",
        profileArgument: "--profile="
      ),
      privateStrategy: .argument("--private"),
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .workspace,
        browserPrivate: true,
        profile: true,
        profilePrivate: false
      )
    )
    let marker = URL(
      fileURLWithPath:
        "/home/Library/Application Support/Chromium Strategy/Local State"
    )
    let fileSystem = DiscoveryFileSystem(files: [
      marker: try fixtureData("chromium-local-state.json")
    ])
    let catalog = BrowserCatalog(
      descriptors: [descriptor],
      applicationLocator: StubApplicationLocator(applications: [
        descriptor.bundleIdentifier: URL(fileURLWithPath: "/Applications/Chromium Strategy.app")
      ]),
      fileSystem: fileSystem,
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let browser = try #require(catalog.scanResult().browsers.first)
    let reconciled = BrowserCatalog.reconcile(discovered: [browser], with: .initial)

    #expect(browser.metadataStatus == .loaded)
    #expect(browser.profiles.map(\.identifier) == ["Default", "Profile 1"])
    #expect(browser.descriptor == descriptor)
    #expect(fileSystem.readURLs == [marker])
    #expect(reconciled.targets.count == 4)
    #expect(
      Set(reconciled.targets.map { ($0.profileIdentity ?? "default") + "|" + $0.mode.rawValue })
        == [
          "default|normal", "default|private", "Default|normal", "Profile 1|normal",
        ]
    )
  }

  @Test func targetCandidatesGateEveryExactDescriptorCapabilityIndependently() {
    let policies: [(BrowserRouteCapabilityPolicy, Set<String>)] = [
      (
        BrowserRouteCapabilityPolicy(
          normal: .unsupported,
          browserPrivate: false,
          profile: false,
          profilePrivate: false
        ),
        []
      ),
      (
        BrowserRouteCapabilityPolicy(
          normal: .workspace,
          browserPrivate: false,
          profile: false,
          profilePrivate: false
        ),
        ["browser|normal"]
      ),
      (
        BrowserRouteCapabilityPolicy(
          normal: .executable,
          browserPrivate: true,
          profile: false,
          profilePrivate: false
        ),
        ["browser|normal", "browser|private"]
      ),
      (
        BrowserRouteCapabilityPolicy(
          normal: .unsupported,
          browserPrivate: false,
          profile: true,
          profilePrivate: false
        ),
        ["profile|normal"]
      ),
      (
        BrowserRouteCapabilityPolicy(
          normal: .unsupported,
          browserPrivate: false,
          profile: false,
          profilePrivate: true
        ),
        ["profile|private"]
      ),
      (
        BrowserRouteCapabilityPolicy(
          normal: .executable,
          browserPrivate: true,
          profile: true,
          profilePrivate: true
        ),
        ["browser|normal", "browser|private", "profile|normal", "profile|private"]
      ),
    ]

    for (index, expectation) in policies.enumerated() {
      let bundleIdentifier = "com.example.capability-policy-\(index)"
      let descriptor = BrowserDescriptor(
        bundleIdentifier: bundleIdentifier,
        family: .chromium,
        displayName: "Capability Browser",
        profileStrategy: .chromium(root: "unused"),
        launchStrategy: .chromium(
          executableRelativePath: "Contents/MacOS/Capability Browser",
          profileArgument: "--profile="
        ),
        privateStrategy: .argument("--private"),
        routeCapabilityPolicy: expectation.0
      )
      let browser = DiscoveredBrowser(
        application: RoutedApplication(
          id: bundleIdentifier,
          family: .chromium,
          displayName: "Capability Browser",
          bundleIdentifier: bundleIdentifier,
          applicationURL: URL(fileURLWithPath: "/Applications/Capability Browser.app"),
          executableURL: nil,
          isAvailable: true
        ),
        profiles: [
          DiscoveredProfile(
            identifier: "Profile 1",
            displayName: "PickVia E2E",
            directoryURL: URL(fileURLWithPath: "/isolated/Profile 1", isDirectory: true)
          )
        ],
        metadataStatus: .loaded,
        privateModeIsAvailable: true,
        descriptor: descriptor
      )

      let result = BrowserCatalog.reconcile(discovered: [browser], with: .initial)
      let actual = Set(
        result.targets.map { target in
          "\(target.profileIdentity == nil ? "browser" : "profile")|\(target.mode.rawValue)"
        })

      #expect(actual == expectation.1)
    }
  }

  @Test func firefoxProfileStrategyControlsMetadataIndependentOfFamily() throws {
    let descriptor = BrowserDescriptor(
      bundleIdentifier: "com.example.firefox-profile-strategy",
      family: .chromium,
      displayName: "Firefox Strategy",
      profileStrategy: .firefox(root: "Library/Application Support/Firefox Strategy"),
      launchStrategy: .workspace,
      privateStrategy: .unsupported,
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .workspace,
        browserPrivate: false,
        profile: false,
        profilePrivate: false
      )
    )
    let root = URL(
      fileURLWithPath: "/home/Library/Application Support/Firefox Strategy",
      isDirectory: true
    )
    let marker = root.appending(path: "profiles.ini")
    let fileSystem = DiscoveryFileSystem(files: [
      marker: try fixtureData("firefox-profiles.ini")
    ])
    let catalog = BrowserCatalog(
      descriptors: [descriptor],
      applicationLocator: StubApplicationLocator(applications: [
        descriptor.bundleIdentifier: URL(fileURLWithPath: "/Applications/Firefox Strategy.app")
      ]),
      fileSystem: fileSystem,
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let browser = try #require(catalog.scanResult().browsers.first)

    #expect(browser.metadataStatus == .loaded)
    #expect(
      Set(browser.profiles.map(\.identifier)) == [
        FirefoxProfileIdentity.identifier(
          for: URL(fileURLWithPath: "/Users/example/Firefox/Profiles/work", isDirectory: true)
        ),
        FirefoxProfileIdentity.identifier(
          for: root.appending(
            path: "Profiles/personal.default-release", directoryHint: .isDirectory)
        ),
      ]
    )
    #expect(fileSystem.readURLs == [marker])
  }

  @Test func scanReturnsOnlyLocatedSupportedApplicationsInDescriptorOrder() throws {
    let chromeURL = URL(fileURLWithPath: "/Applications/Google Chrome.app", isDirectory: true)
    let firefoxURL = URL(fileURLWithPath: "/Applications/Firefox.app", isDirectory: true)
    let localStateURL = URL(
      fileURLWithPath: "/home/Library/Application Support/Google/Chrome/Local State")
    let profilesURL = URL(fileURLWithPath: "/home/Library/Application Support/Firefox/profiles.ini")
    let locator = StubApplicationLocator(applications: [
      "com.google.Chrome": chromeURL,
      "org.mozilla.firefox": firefoxURL,
      "com.example.Unsupported": URL(fileURLWithPath: "/Applications/Unsupported.app"),
    ])
    let fileSystem = DiscoveryFileSystem(files: [
      localStateURL: try fixtureData("chromium-local-state.json"),
      profilesURL: try fixtureData("firefox-profiles.ini"),
    ])
    let catalog = BrowserCatalog(
      applicationLocator: locator,
      fileSystem: fileSystem,
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let discovered = catalog.scanResult().browsers

    #expect(
      discovered.map(\.application.bundleIdentifier) == [
        "com.google.Chrome", "org.mozilla.firefox",
      ])
    #expect(discovered[0].profiles.map(\.identifier) == ["Default", "Profile 1"])
    #expect(
      Set(discovered[1].profiles.map(\.identifier)) == [
        FirefoxProfileIdentity.identifier(
          for: URL(fileURLWithPath: "/Users/example/Firefox/Profiles/work", isDirectory: true)
        ),
        FirefoxProfileIdentity.identifier(
          for: URL(
            fileURLWithPath:
              "/home/Library/Application Support/Firefox/Profiles/personal.default-release",
            isDirectory: true
          )
        ),
      ])
    #expect(
      locator.requestedBundleIdentifiers == BrowserDescriptor.supported.map(\.bundleIdentifier))
    #expect(fileSystem.readURLs == [localStateURL, profilesURL])
  }

  @Test func unreadableConventionalRootIsDamagedWithoutBlockingOtherBrowsers() throws {
    let chromeURL = URL(fileURLWithPath: "/Applications/Google Chrome.app", isDirectory: true)
    let firefoxURL = URL(fileURLWithPath: "/Applications/Firefox.app", isDirectory: true)
    let localStateURL = URL(
      fileURLWithPath: "/home/Library/Application Support/Google/Chrome/Local State")
    let profilesURL = URL(fileURLWithPath: "/home/Library/Application Support/Firefox/profiles.ini")
    let fileSystem = DiscoveryFileSystem(
      files: [localStateURL: try fixtureData("chromium-local-state.json")],
      readErrors: [profilesURL: CocoaError(.fileReadNoPermission)]
    )
    let catalog = BrowserCatalog(
      applicationLocator: StubApplicationLocator(applications: [
        "com.google.Chrome": chromeURL,
        "org.mozilla.firefox": firefoxURL,
      ]),
      fileSystem: fileSystem,
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let result = catalog.scanResult()

    #expect(result.browsers.count == 2)
    #expect(result.browsers[0].profiles.count == 2)
    #expect(result.browsers[1].metadataStatus == .accessDenied)
  }

  @Test func conventionalMarkerIOFailureIsDamaged() {
    let marker = URL(
      fileURLWithPath: "/home/Library/Application Support/Firefox/profiles.ini")
    let catalog = BrowserCatalog(
      descriptors: [firefoxDescriptor],
      applicationLocator: StubApplicationLocator(applications: [
        "org.mozilla.firefox": URL(fileURLWithPath: "/Applications/Firefox.app")
      ]),
      fileSystem: DiscoveryFileSystem(
        files: [:],
        readErrors: [marker: POSIXError(.EIO)]
      ),
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let result = catalog.scanResult()

    #expect(result.browsers.first?.metadataStatus == .metadataDamaged)
  }

  @Test func overrideMarkerTypeFailureIsDamaged() {
    let grantedRoot = URL(fileURLWithPath: "/Granted/Firefox", isDirectory: true)
    let marker = grantedRoot.appending(path: "profiles.ini")
    let catalog = BrowserCatalog(
      descriptors: [firefoxDescriptor],
      applicationLocator: StubApplicationLocator(applications: [
        "org.mozilla.firefox": URL(fileURLWithPath: "/Applications/Firefox.app")
      ]),
      fileSystem: DiscoveryFileSystem(
        files: [:],
        readErrors: [marker: CocoaError(.fileReadInapplicableStringEncoding)]
      ),
      profileRootOverrides: ["org.mozilla.firefox": grantedRoot],
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let result = catalog.scanResult()

    #expect(result.browsers.first?.metadataStatus == .metadataDamaged)
  }

  @Test func malformedFirefoxNumericProfileSectionIsMetadataDamaged() {
    let marker = URL(
      fileURLWithPath: "/home/Library/Application Support/Firefox/profiles.ini")
    let catalog = BrowserCatalog(
      descriptors: [firefoxDescriptor],
      applicationLocator: StubApplicationLocator(applications: [
        "org.mozilla.firefox": URL(fileURLWithPath: "/Applications/Firefox.app")
      ]),
      fileSystem: DiscoveryFileSystem(files: [
        marker: Data(
          """
          [Profile0]
          Name=Duplicate Name
          IsRelative=1
          """.utf8)
      ]),
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let result = catalog.scanResult()

    #expect(result.browsers.first?.metadataStatus == .metadataDamaged)
    #expect(result.browsers.first?.profiles.isEmpty == true)
  }

  @Test func malformedChromiumMetadataDoesNotAbortFirefoxDiscovery() throws {
    let localStateURL = URL(
      fileURLWithPath: "/home/Library/Application Support/Google/Chrome/Local State")
    let profilesURL = URL(fileURLWithPath: "/home/Library/Application Support/Firefox/profiles.ini")
    let catalog = BrowserCatalog(
      applicationLocator: StubApplicationLocator(applications: [
        "com.google.Chrome": URL(fileURLWithPath: "/Applications/Google Chrome.app"),
        "org.mozilla.firefox": URL(fileURLWithPath: "/Applications/Firefox.app"),
      ]),
      fileSystem: DiscoveryFileSystem(files: [
        localStateURL: Data("not json".utf8),
        profilesURL: try fixtureData("firefox-profiles.ini"),
      ]),
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let result = catalog.scanResult()

    #expect(result.browsers.count == 2)
    #expect(result.browsers[0].metadataStatus == .metadataDamaged)
    #expect(result.browsers[1].profiles.count == 2)
  }

  @Test func missingConventionalMarkerIsMetadataAbsent() {
    let catalog = BrowserCatalog(
      descriptors: [chromeDescriptor],
      applicationLocator: StubApplicationLocator(applications: [
        "com.google.Chrome": URL(fileURLWithPath: "/Applications/Google Chrome.app")
      ]),
      fileSystem: DiscoveryFileSystem(
        files: [:],
        readErrors: [
          URL(
            fileURLWithPath:
              "/home/Library/Application Support/Google/Chrome/Local State"
          ): CocoaError(.fileReadNoSuchFile)
        ]
      ),
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let result = catalog.scanResult()

    #expect(result.browsers.first?.metadataStatus == .metadataAbsent)
  }

  @Test func profileRootOverrideUsesOverrideRoot() throws {
    let grantedRoot = URL(fileURLWithPath: "/Granted/Chrome", isDirectory: true)
    let marker = grantedRoot.appending(path: "Local State")
    let fileSystem = DiscoveryFileSystem(files: [
      marker: try fixtureData("chromium-local-state.json")
    ])
    let catalog = BrowserCatalog(
      descriptors: [chromeDescriptor],
      applicationLocator: StubApplicationLocator(applications: [
        "com.google.Chrome": URL(fileURLWithPath: "/Applications/Google Chrome.app")
      ]),
      fileSystem: fileSystem,
      profileRootOverrides: ["com.google.Chrome": grantedRoot],
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let result = catalog.scanResult()

    #expect(result.browsers.first?.metadataStatus == .loaded)
    #expect(result.browsers.first?.profiles.map(\.identifier) == ["Default", "Profile 1"])
    #expect(
      result.browsers.first?.profiles.map(\.directoryURL?.path) == [
        grantedRoot.appending(path: "Default", directoryHint: .isDirectory).path,
        grantedRoot.appending(path: "Profile 1", directoryHint: .isDirectory).path,
      ])
    let reconciled = catalog.reconcile(discovered: result.browsers, with: .initial)
    #expect(
      reconciled.targets.first { $0.profileIdentifier == "Profile 1" && $0.mode == .normal }?
        .profileLaunchPath
        == grantedRoot.appending(path: "Profile 1", directoryHint: .isDirectory).path
    )
    #expect(fileSystem.readURLs == [marker])
  }

  @Test func rootOverridePreservesSoleFirefoxDefaultAsPolicyGatedProfileRoute() throws {
    let grantedRoot = URL(fileURLWithPath: "/Granted/Firefox", isDirectory: true)
    let conventionalRoot = URL(
      fileURLWithPath: "/home/Library/Application Support/Firefox",
      isDirectory: true
    )
    let metadata = Data(
      """
      [Profile0]
      Name=PickVia E2E
      IsRelative=1
      Path=Profiles/pickvia-e2e
      Default=1
      """.utf8)
    let grantedMarker = grantedRoot.appending(path: "profiles.ini")
    let conventionalMarker = conventionalRoot.appending(path: "profiles.ini")
    let applicationURL = URL(fileURLWithPath: "/Applications/Firefox.app")

    let grantedCatalog = BrowserCatalog(
      descriptors: [firefoxDescriptor],
      applicationLocator: StubApplicationLocator(applications: [
        firefoxDescriptor.bundleIdentifier: applicationURL
      ]),
      fileSystem: DiscoveryFileSystem(files: [grantedMarker: metadata]),
      profileRootOverrides: [
        firefoxDescriptor.bundleIdentifier: grantedRoot
      ],
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let granted = grantedCatalog.reconcile(
      discovered: grantedCatalog.scanResult().browsers,
      with: .initial
    )
    let grantedProfileTargets = granted.targets.filter { $0.profileIdentity != nil }
    let grantedProfile = try #require(grantedProfileTargets.first)
    #expect(grantedProfileTargets.map(\.mode) == [.normal, .private])
    #expect(grantedProfileTargets.last?.isEnabled == false)
    #expect(grantedProfile.mode == .normal)
    #expect(grantedProfile.profileIdentifier == "PickVia E2E")
    #expect(
      grantedProfile.profileLaunchPath
        == grantedRoot.appending(
          path: "Profiles/pickvia-e2e",
          directoryHint: .isDirectory
        ).path
    )

    let profileDisabled = BrowserDescriptor(
      bundleIdentifier: firefoxDescriptor.bundleIdentifier,
      family: firefoxDescriptor.family,
      displayName: firefoxDescriptor.displayName,
      profileStrategy: firefoxDescriptor.profileStrategy,
      launchStrategy: firefoxDescriptor.launchStrategy,
      privateStrategy: firefoxDescriptor.privateStrategy,
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: firefoxDescriptor.routeCapabilityPolicy.normal,
        browserPrivate: firefoxDescriptor.routeCapabilityPolicy.browserPrivate,
        profile: false,
        profilePrivate: false
      )
    )
    let disabledCatalog = BrowserCatalog(
      descriptors: [profileDisabled],
      applicationLocator: StubApplicationLocator(applications: [
        profileDisabled.bundleIdentifier: applicationURL
      ]),
      fileSystem: DiscoveryFileSystem(files: [grantedMarker: metadata]),
      profileRootOverrides: [
        profileDisabled.bundleIdentifier: grantedRoot
      ],
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )
    let disabled = disabledCatalog.reconcile(
      discovered: disabledCatalog.scanResult().browsers,
      with: .initial
    )
    #expect(disabled.targets.allSatisfy { $0.profileIdentity == nil })

    let conventionalCatalog = BrowserCatalog(
      descriptors: [firefoxDescriptor],
      applicationLocator: StubApplicationLocator(applications: [
        firefoxDescriptor.bundleIdentifier: applicationURL
      ]),
      fileSystem: DiscoveryFileSystem(files: [conventionalMarker: metadata]),
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )
    let conventional = conventionalCatalog.reconcile(
      discovered: conventionalCatalog.scanResult().browsers,
      with: .initial
    )
    #expect(conventional.targets.allSatisfy { $0.profileIdentity == nil })
  }

  @Test func overrideChromiumRootRejectsNestedIdentifierWithoutLaunchPath() {
    let grantedRoot = URL(fileURLWithPath: "/Granted/Chrome", isDirectory: true)
    let marker = grantedRoot.appending(path: "Local State")
    let fileSystem = DiscoveryFileSystem(files: [
      marker: Data(
        #"{"profile":{"info_cache":{"nested/profile":{"name":"PickVia E2E"}}}}"#.utf8)
    ])
    let catalog = BrowserCatalog(
      descriptors: [chromeDescriptor],
      applicationLocator: StubApplicationLocator(applications: [
        "com.google.Chrome": URL(fileURLWithPath: "/Applications/Google Chrome.app")
      ]),
      fileSystem: fileSystem,
      profileRootOverrides: ["com.google.Chrome": grantedRoot],
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let result = catalog.scanResult()

    #expect(result.browsers.first?.metadataStatus == .loaded)
    #expect(result.browsers.first?.profiles.isEmpty == true)
  }

  @Test func overrideRootWithoutRequiredMarkerIsMetadataAbsent() {
    let grantedRoot = URL(fileURLWithPath: "/Moved/Chrome", isDirectory: true)
    let catalog = BrowserCatalog(
      descriptors: [chromeDescriptor],
      applicationLocator: StubApplicationLocator(applications: [
        "com.google.Chrome": URL(fileURLWithPath: "/Applications/Google Chrome.app")
      ]),
      fileSystem: DiscoveryFileSystem(files: [:]),
      profileRootOverrides: ["com.google.Chrome": grantedRoot],
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let result = catalog.scanResult()

    #expect(result.browsers.first?.metadataStatus == .metadataAbsent)
  }

  @Test func targetedScanInspectsOnlyMatchingDescriptor() throws {
    let chromeMarker = URL(
      fileURLWithPath: "/home/Library/Application Support/Google/Chrome/Local State")
    let firefoxMarker = URL(
      fileURLWithPath: "/home/Library/Application Support/Firefox/profiles.ini")
    let locator = StubApplicationLocator(applications: [
      "com.google.Chrome": URL(fileURLWithPath: "/Applications/Google Chrome.app"),
      "org.mozilla.firefox": URL(fileURLWithPath: "/Applications/Firefox.app"),
    ])
    let fileSystem = DiscoveryFileSystem(files: [
      chromeMarker: try fixtureData("chromium-local-state.json"),
      firefoxMarker: try fixtureData("firefox-profiles.ini"),
    ])
    let catalog = BrowserCatalog(
      descriptors: [chromeDescriptor, firefoxDescriptor],
      applicationLocator: locator,
      fileSystem: fileSystem,
      homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
    )

    let result = catalog.scanResult(for: "com.google.Chrome")

    #expect(result?.application.bundleIdentifier == "com.google.Chrome")
    #expect(locator.requestedBundleIdentifiers == ["com.google.Chrome"])
    #expect(fileSystem.readURLs == [chromeMarker])
  }

  @Test func emptyProfileMetadataCreatesUnprofiledNormalAndPrivateFallbacks() {
    let result = BrowserCatalog.reconcile(
      discovered: [chrome(profiles: [], metadataStatus: .metadataAbsent)],
      with: .initial
    )

    #expect(result.targets.count == 2)
    #expect(result.targets.map(\.profileIdentifier) == [nil, nil])
    #expect(result.targets.map(\.mode) == [.normal, .private])
    #expect(result.targets.map(\.isEnabled) == [true, true])
  }

  @Test func reconcileRetainsMailCapabilityAndAppendsMailTargetsUnchanged() throws {
    let discovered = chrome(profiles: [], metadataStatus: .metadataAbsent)
    let combinedApplication = RoutedApplication(
      id: discovered.application.id,
      displayName: discovered.application.displayName,
      bundleIdentifier: discovered.application.bundleIdentifier,
      capabilities: [
        .browser(family: .chromium, isAvailable: false),
        .mail(isAvailable: true),
      ],
      applicationURL: discovered.application.applicationURL,
      browserExecutableURL: discovered.application.browserExecutableURL
    )
    let mailTarget = RouteTarget(
      id: RouteTarget.mailID(bundleIdentifier: combinedApplication.bundleIdentifier),
      applicationID: combinedApplication.id,
      label: "Google Chrome Mail",
      isEnabled: false,
      sortOrder: 42,
      origin: .detected,
      availability: .unavailable,
      capability: .mail
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [combinedApplication],
      targets: [mailTarget]
    )

    let result = BrowserCatalog.reconcile(discovered: [discovered], with: config)

    let application = try #require(result.applications.first)
    #expect(application.browserFamily == .chromium)
    #expect(application.isAvailable(for: .web))
    #expect(application.supports(.mail))
    #expect(application.isAvailable(for: .mail))
    #expect(result.targets.last == mailTarget)
    #expect(result.targets.last?.sortOrder == 42)
    #expect(result.targets.dropLast().allSatisfy { $0.routeKind == .web })
  }

  @Test func detectedTargetDefaultsEnableOnlyBrowserPrivateAndAllNormalTargets() {
    let discovered = chrome(profiles: [
      DiscoveredProfile(
        identifier: "Default",
        displayName: "Personal",
        directoryURL: nil,
        isDefault: true
      ),
      DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil),
    ])

    let result = BrowserCatalog.reconcile(discovered: [discovered], with: .initial)
    let values = result.targets.map { target in
      (target.profileIdentity == nil, target.mode, target.isEnabled)
    }

    #expect(values.count == 6)
    #expect(values[0].0 && values[0].1 == .normal && values[0].2)
    #expect(values[1].0 && values[1].1 == .private && values[1].2)
    #expect(!values[2].0 && values[2].1 == .normal && values[2].2)
    #expect(!values[3].0 && values[3].1 == .private && !values[3].2)
    #expect(!values[4].0 && values[4].1 == .normal && values[4].2)
    #expect(!values[5].0 && values[5].1 == .private && !values[5].2)
  }

  @Test func damagedMetadataPreservesExistingProfileButMarksItUnavailable() throws {
    let existingTarget = target(
      bundleID: "com.google.Chrome",
      profileID: "Profile 1",
      label: "Work",
      enabled: true,
      order: 0
    )
    let existing = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome(profileID: "Profile 1", profileName: "Work").application],
      targets: [existingTarget]
    )

    let result = BrowserCatalog.reconcile(
      discovered: [chrome(profiles: [], metadataStatus: .metadataDamaged)],
      with: existing
    )

    #expect(result.targets.first { $0.id == existingTarget.id }?.availability == .unavailable)
    #expect(result.targets.contains { $0.profileIdentifier == nil && $0.mode == .normal })
    #expect(result.targets.contains { $0.profileIdentifier == nil && $0.mode == .private })
  }

  @Test func chromiumAbsorbsDefaultOnlyWhenItIsTheSoleProfile() {
    let singleProfile = chrome(profiles: [
      DiscoveredProfile(
        identifier: "Default",
        displayName: "Personal",
        directoryURL: nil,
        isDefault: true
      )
    ])

    let singleResult = BrowserCatalog.reconcile(discovered: [singleProfile], with: .initial)
    let singleChromeTargets = singleResult.targets.filter {
      $0.applicationID == singleProfile.application.id
    }

    #expect(singleChromeTargets.map(\.profileIdentifier) == [nil, nil])
    #expect(singleChromeTargets.filter { $0.profileIdentity == "Default" }.isEmpty)
    #expect(singleChromeTargets[0].mode == .normal)
    #expect(singleChromeTargets[0].isEnabled)
    #expect(singleChromeTargets[1].mode == .private)
    #expect(singleChromeTargets[1].isEnabled)

    let multiProfile = chrome(profiles: [
      DiscoveredProfile(
        identifier: "Default",
        displayName: "Personal",
        directoryURL: nil,
        isDefault: true
      ),
      DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil),
    ])

    let multiResult = BrowserCatalog.reconcile(discovered: [multiProfile], with: .initial)
    let multiChromeTargets = multiResult.targets.filter {
      $0.applicationID == multiProfile.application.id
    }

    #expect(
      multiChromeTargets.map(\.profileIdentifier)
        == [nil, nil, "Default", "Default", "Profile 1", "Profile 1"])
    #expect(multiChromeTargets.prefix(2).map(\.mode) == [.normal, .private])
    #expect(multiChromeTargets.first?.isEnabled == true)
    #expect(multiChromeTargets.contains { $0.profileIdentity == "Default" && $0.mode == .normal && $0.isEnabled })
    #expect(multiChromeTargets.contains { $0.profileIdentity == "Default" && $0.mode == .private && !$0.isEnabled })
  }

  @Test func multiProfileEdgeExposesDefaultDisplayNameAndTransitionsAcrossRescans() throws {
    let root = URL(filePath: "/Users/example/Library/Application Support/Microsoft Edge", directoryHint: .isDirectory)
    let workProfile = DiscoveredProfile(
      identifier: "Default",
      displayName: "Work",
      directoryURL: root.appending(path: "Default", directoryHint: .isDirectory),
      isDefault: true
    )
    let secondProfile = DiscoveredProfile(
      identifier: "Profile 1",
      displayName: "Profile B",
      directoryURL: root.appending(path: "Profile 1", directoryHint: .isDirectory),
      isDefault: false
    )

    let singleScan = capabilityBrowser(
      bundleIdentifier: "com.microsoft.edgemac",
      persistedFamily: .chromium,
      profiles: [workProfile],
      metadataStatus: .loaded,
      privateModeIsAvailable: true
    )
    let afterFirstScan = BrowserCatalog.reconcile(discovered: [singleScan], with: .initial)
    #expect(afterFirstScan.targets.map(\.profileIdentifier) == [nil, nil])

    let multiScan = capabilityBrowser(
      bundleIdentifier: "com.microsoft.edgemac",
      persistedFamily: .chromium,
      profiles: [workProfile, secondProfile],
      metadataStatus: .loaded,
      privateModeIsAvailable: true
    )
    let afterSecondScan = BrowserCatalog.reconcile(discovered: [multiScan], with: afterFirstScan)
    let edgeTargets = afterSecondScan.targets.filter { $0.applicationID == "com.microsoft.edgemac" }

    #expect(edgeTargets.map(\.profileIdentifier) == [nil, nil, "Default", "Profile 1"])
    #expect(edgeTargets.prefix(2).map(\.mode) == [.normal, .private])
    #expect(edgeTargets.first?.id == afterFirstScan.targets.first?.id)
    let defaultTarget = try #require(edgeTargets.first { $0.profileIdentity == "Default" })
    #expect(defaultTarget.label == "Work")
    #expect(defaultTarget.profileDisplayName == "Work")
    #expect(defaultTarget.profileLaunchPath == workProfile.directoryURL?.path)
    #expect(defaultTarget.mode == .normal)
    #expect(defaultTarget.isEnabled)
    #expect(defaultTarget.availability == .available)

    let profileBTarget = try #require(edgeTargets.first { $0.profileIdentity == "Profile 1" })
    #expect(profileBTarget.label == "Profile B")
    #expect(profileBTarget.profileDisplayName == "Profile B")
    #expect(profileBTarget.profileLaunchPath == secondProfile.directoryURL?.path)
    #expect(profileBTarget.mode == .normal)
    #expect(profileBTarget.isEnabled)
    #expect(profileBTarget.availability == .available)

    // Removing the second profile retains the browser-level normal target, keeps an
    // already-created Default target available, and marks Profile 1 unavailable.
    let afterThirdScan = BrowserCatalog.reconcile(discovered: [singleScan], with: afterSecondScan)
    #expect(
      afterThirdScan.targets.contains {
        $0.id == "com.microsoft.edgemac||normal" && $0.availability == .available
      })
    let rescannedDefault = try #require(
      afterThirdScan.targets.first { $0.id == defaultTarget.id })
    let rescannedProfileB = try #require(
      afterThirdScan.targets.first { $0.id == profileBTarget.id })
    #expect(rescannedDefault.availability == .available)
    #expect(rescannedDefault.profileLaunchPath == workProfile.directoryURL?.path)
    #expect(rescannedProfileB.availability == .unavailable)
  }

  @Test func firefoxAbsorbsDefaultOnlyWhenItIsTheSoleProfile() {
    let root = URL(fileURLWithPath: "/Users/example/Firefox/Profiles", isDirectory: true)
    let first = DiscoveredProfile(
      identifier: "first", displayName: "First", directoryURL: root.appending(path: "first"),
      launchIdentifier: "First", isDefault: true)
    let second = DiscoveredProfile(
      identifier: "second", displayName: "Second", directoryURL: root.appending(path: "second"),
      launchIdentifier: "Second", isDefault: true)
    let work = DiscoveredProfile(
      identifier: "work", displayName: "Work", directoryURL: root.appending(path: "work"),
      launchIdentifier: "Work")

    let soleDefault = BrowserCatalog.reconcile(
      discovered: [firefox(profiles: [first])],
      with: .initial
    )
    #expect(soleDefault.targets.filter { $0.profileIdentity == "first" }.isEmpty)
    #expect(
      soleDefault.targets.contains {
        $0.profileIdentifier == nil && $0.profileIdentity == nil && $0.mode == .normal
      })
    #expect(
      soleDefault.targets.contains {
        $0.profileIdentifier == nil && $0.profileIdentity == nil && $0.mode == .private
      })

    let multiWithUniqueDefault = BrowserCatalog.reconcile(
      discovered: [firefox(profiles: [first, work])],
      with: .initial
    )
    #expect(multiWithUniqueDefault.targets.contains { $0.profileIdentity == "first" && $0.mode == .normal })
    #expect(multiWithUniqueDefault.targets.contains { $0.profileIdentity == "work" && $0.mode == .normal })
    #expect(
      multiWithUniqueDefault.targets.contains {
        $0.profileIdentifier == nil && $0.profileIdentity == nil && $0.mode == .normal
      })
    #expect(
      multiWithUniqueDefault.targets.contains {
        $0.profileIdentifier == nil && $0.profileIdentity == nil && $0.mode == .private
      })

    let ambiguous = BrowserCatalog.reconcile(
      discovered: [firefox(profiles: [first, second])],
      with: .initial
    )
    #expect(ambiguous.targets.contains { $0.profileIdentity == "first" })
    #expect(ambiguous.targets.contains { $0.profileIdentity == "second" })
    #expect(
      ambiguous.targets.contains {
        $0.profileIdentifier == nil && $0.profileIdentity == nil && $0.mode == .normal
      })
    #expect(
      ambiguous.targets.contains {
        $0.profileIdentifier == nil && $0.profileIdentity == nil && $0.mode == .private
      })
  }

  @Test func safariKeepsBrowserLevelNormalTargetEvenWithMultipleProfiles() throws {
    let safariDescriptor = try #require(
      BrowserDescriptor.descriptor(forBundleIdentifier: "com.apple.Safari")
    )
    let safariApp = RoutedApplication(
      id: safariDescriptor.bundleIdentifier,
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: safariDescriptor.bundleIdentifier,
      applicationURL: URL(filePath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let personal = DiscoveredProfile(
      identifier: "NewPersonalWindow?isDefaultProfile=true",
      displayName: "Personal",
      directoryURL: nil,
      isDefault: false
    )
    let work = DiscoveredProfile(
      identifier: "NewWorkWindow?isDefaultProfile=false",
      displayName: "Work",
      directoryURL: nil,
      isDefault: false
    )
    let discovered = DiscoveredBrowser(
      application: safariApp,
      profiles: [personal, work],
      metadataStatus: .loaded,
      privateModeIsAvailable: false,
      descriptor: safariDescriptor
    )

    let reconciled = BrowserCatalog.reconcile(discovered: [discovered], with: .initial)
    #expect(
      reconciled.targets.contains {
        $0.id == "com.apple.Safari||normal" && $0.availability == .available
      })
    #expect(reconciled.targets.contains { $0.profileIdentity == personal.identifier })
    #expect(reconciled.targets.contains { $0.profileIdentity == work.identifier })
  }

  @Test func savedBrowserRuleKeepsItsSelectedBrowserWhenProfilesAreFound() throws {
    let chromeApp = chrome(profiles: []).application
    let firefoxApp = firefox(profiles: []).application
    let v151ChromeNormal = RouteTarget(
      id: "com.google.Chrome||normal",
      browserID: chromeApp.id,
      label: "Google Chrome",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let v151ChromePrivate = RouteTarget(
      id: "com.google.Chrome||private",
      browserID: chromeApp.id,
      label: "Google Chrome Private",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .private,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .available
    )
    let manualChromeNormal = unprofiledManualTarget(browserID: chromeApp.id)
    let v151FirefoxNormal = RouteTarget(
      id: "org.mozilla.firefox||normal",
      browserID: firefoxApp.id,
      label: "Firefox",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 2,
      origin: .detected,
      availability: .available
    )
    let v151Config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chromeApp, firefoxApp],
      targets: [v151ChromeNormal, v151ChromePrivate, manualChromeNormal, v151FirefoxNormal]
    )

    let chromeMulti = chrome(profiles: [
      DiscoveredProfile(identifier: "Default", displayName: "Personal", directoryURL: nil, isDefault: true),
      DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil),
    ])
    let ffRoot = URL(fileURLWithPath: "/Users/example/Firefox/Profiles", isDirectory: true)
    let firefoxMulti = firefox(profiles: [
      DiscoveredProfile(
        identifier: "default-release", displayName: "Default",
        directoryURL: ffRoot.appending(path: "default-release"), launchIdentifier: "default-release",
        isDefault: true),
      DiscoveredProfile(
        identifier: "work", displayName: "Work",
        directoryURL: ffRoot.appending(path: "work"), launchIdentifier: "Work"),
    ])

    let upgraded = BrowserCatalog.reconcile(
      discovered: [chromeMulti, firefoxMulti],
      with: v151Config
    )

    #expect(upgraded.targets.contains { $0.id == "com.google.Chrome||normal" })
    #expect(upgraded.targets.contains { $0.id == "org.mozilla.firefox||normal" })
    #expect(upgraded.targets.contains { $0.id == "com.google.Chrome||private" && $0.availability == .available })
    #expect(upgraded.targets.contains { $0.id == "org.mozilla.firefox||private" && $0.availability == .available })
    #expect(upgraded.targets.contains { $0.id == manualChromeNormal.id && $0.origin == .manual && $0.availability == .available })
    #expect(upgraded.targets.contains { $0.profileIdentity == "Default" && $0.mode == .normal })
    #expect(upgraded.targets.contains { $0.profileIdentity == "Profile 1" && $0.mode == .normal })
    #expect(upgraded.targets.contains { $0.profileIdentity == "default-release" && $0.mode == .normal })
    #expect(upgraded.targets.contains { $0.profileIdentity == "work" && $0.mode == .normal })

    // Finding profiles must not substitute a profile for an explicit browser rule.
    let snapshot = MutableTargetSnapshot()
    snapshot.publish(upgraded)
    let policy = RoutingPolicy(
      usualAction: .ask,
      rules: [
        RoutingRule(
          name: "Legacy Chrome",
          conditions: [.host("example.com", includeSubdomains: false)],
          action: .open("com.google.Chrome||normal")
        )
      ]
    )
    let request = RoutingRequest(kind: .web, url: URL(string: "https://example.com/")!)
    let decision = RoutingPolicyEvaluator.decide(
      request,
      policy: policy,
      available: snapshot.availableSnapshot(for: .web)
    )
    #expect(decision.outcome == .open("com.google.Chrome||normal"))

    // An older saved setup with no browser entry must not silently start routing links.
    let profilesOnly = PickViaConfig(schemaVersion: upgraded.schemaVersion, applications: upgraded.applications,
      targets: upgraded.targets.filter { $0.id != "com.google.Chrome||normal" })
    let denied = BrowserCatalog.reconcile(
      discovered: [chrome(profiles: [], metadataStatus: .accessDenied), firefoxMulti], with: profilesOnly)
    for state in [denied, BrowserCatalog.reconcile(discovered: [chromeMulti, firefoxMulti], with: denied),
      BrowserCatalog.reconcile(discovered: [chromeMulti, firefoxMulti], with: profilesOnly)]
    {
      snapshot.publish(state)
      let inactive = RoutingPolicyEvaluator.decide(request, policy: policy, available: snapshot.availableSnapshot(for: .web))
      #expect(inactive.outcome == .choose)
    }

    let chromeSingle = chrome(profiles: [
      DiscoveredProfile(identifier: "Default", displayName: "Personal", directoryURL: nil, isDefault: true)
    ])
    let downgraded = BrowserCatalog.reconcile(discovered: [chromeSingle, firefoxMulti], with: upgraded)
    #expect(downgraded.targets.contains { $0.id == "com.google.Chrome||normal" && $0.availability == .available })
    snapshot.publish(downgraded)
    let restoredDecision = RoutingPolicyEvaluator.decide(
      request,
      policy: policy,
      available: snapshot.availableSnapshot(for: .web)
    )
    #expect(restoredDecision.outcome == .open("com.google.Chrome||normal"))
  }

  @Test(arguments: ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition"])
  func verifiedFirefoxNamedPrivateChoiceIsSeparateAndStartsDisabled(bundleID: String) throws {
    let root = URL(filePath: "/Users/example/Firefox/Profiles", directoryHint: .isDirectory)
    let profile = DiscoveredProfile(identifier: "work", displayName: "Work",
      directoryURL: root.appending(path: "work"), launchIdentifier: "Work")
    let browser = capabilityBrowser(bundleIdentifier: bundleID, persistedFamily: .firefox,
      profiles: [profile], metadataStatus: .loaded, privateModeIsAvailable: true)
    let result = BrowserCatalog.reconcile(discovered: [browser], with: .initial)
    let named = result.targets.filter { $0.profileIdentity == "work" }
    let standard = try #require(named.first { $0.mode == .normal })
    let privateTarget = try #require(named.first { $0.mode == .private })
    #expect(named.count == 2)
    #expect(standard.id != privateTarget.id)
    #expect(privateTarget.profileLaunchPath == standard.profileLaunchPath)
    #expect(standard.isEnabled)
    #expect(!privateTarget.isEnabled)
  }

  @Test func damagedMetadataStillCreatesBrowserDefaultPair() {
    let browser = chrome(profiles: [], metadataStatus: .metadataDamaged)
    let result = BrowserCatalog.reconcile(discovered: [browser], with: .initial)
    #expect(result.targets.map(\.profileIdentifier) == [nil, nil])
    #expect(result.targets.allSatisfy { $0.availability == .available })
  }

  @Test func damagedMetadataAddsFallbackAndPreservesCustomizedProfileAsUnavailable() throws {
    let existingTarget = target(
      bundleID: "com.google.Chrome",
      profileID: "Profile 1",
      label: "Client Work",
      enabled: false,
      order: 7
    )
    let manual = unprofiledManualTarget(browserID: "com.google.Chrome")
    let existing = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome(profileID: "Profile 1", profileName: "Work").application],
      targets: [existingTarget, manual]
    )

    let result = BrowserCatalog.reconcile(
      discovered: [
        chrome(
          profiles: [
            DiscoveredProfile(
              identifier: "stale-profile",
              displayName: "Stale Profile",
              directoryURL: nil
            )
          ],
          metadataStatus: .metadataDamaged
        )
      ],
      with: existing
    )

    let preserved = try #require(result.targets.first { $0.id == existingTarget.id })
    #expect(preserved.label == "Client Work")
    #expect(preserved.availability == .unavailable)
    #expect(preserved.isEnabled == false)
    #expect(preserved.sortOrder == 7)
    #expect(result.targets.contains { $0.profileIdentity == nil && $0.mode == .normal })
    #expect(result.targets.contains { $0.profileIdentity == nil && $0.mode == .private })
    let manualDefault = try #require(result.targets.first { $0.id == manual.id })
    #expect(manualDefault.label == manual.label)
    #expect(manualDefault.profileIdentifier == nil)
    #expect(manualDefault.profileDisplayName == nil)
    #expect(manualDefault.profileIdentity == nil)
    #expect(manualDefault.profileLaunchPath == nil)
    #expect(manualDefault.availability == .available)
  }

  @Test func loadedScanRestoresStableProfileAfterDamagedMetadataWithoutDuplicate() throws {
    let original = BrowserCatalog.reconcile(
      discovered: [chrome(profileID: "Profile 1", profileName: "Work")],
      with: .initial
    )
    let damaged = BrowserCatalog.reconcile(
      discovered: [chrome(profiles: [], metadataStatus: .metadataDamaged)],
      with: original
    )

    let restored = BrowserCatalog.reconcile(
      discovered: [chrome(profileID: "Profile 1", profileName: "Renamed")],
      with: damaged
    )

    let profileTargets = restored.targets.filter { $0.profileIdentity == "Profile 1" }
    #expect(profileTargets.count == 2)
    #expect(profileTargets.allSatisfy { $0.availability == .available })
    #expect(Set(restored.targets.map(\.id)).count == restored.targets.count)
  }

  @Test func firefoxRenameReconcilesByNormalizedProfilePath() throws {
    let path = URL(fileURLWithPath: "/Users/example/Firefox/Profiles/work", isDirectory: true)
    let original = firefox(profilePath: path, profileName: "Work")
    let initial = BrowserCatalog.reconcile(discovered: [original], with: .initial)
    let normal = try #require(
      initial.targets.first {
        $0.profileIdentity == FirefoxProfileIdentity.identifier(for: path) && $0.mode == .normal
      })
    let customized = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: initial.browsers,
      targets: initial.targets.map {
        $0.id == normal.id ? copy($0, label: "Client", enabled: false) : $0
      }
    )

    let renamed = BrowserCatalog.reconcile(
      discovered: [firefox(profilePath: path, profileName: "Renamed")],
      with: customized
    )
    let reconciled = try #require(renamed.targets.first { $0.id == normal.id })

    #expect(reconciled.label == "Client")
    #expect(!reconciled.isEnabled)
    #expect(reconciled.profileIdentifier == "Renamed")
    #expect(reconciled.profileIdentity == FirefoxProfileIdentity.identifier(for: path))
    #expect(reconciled.profileLaunchPath == path.standardizedFileURL.path)
  }



  @Test func firefoxDuplicateNamesRemainDistinctByPathAcrossModes() {
    let browser = firefox(
      profiles: [
        firefoxProfile(path: "/profiles/one", name: "Same"),
        firefoxProfile(path: "/profiles/two", name: "Same"),
      ])

    let result = BrowserCatalog.reconcile(discovered: [browser], with: .initial)

    let named = result.targets.filter { $0.profileIdentity != nil }
    #expect(named.count == 4)
    #expect(Set(named.map(\.id)).count == 4)
    #expect(Set(named.compactMap(\.profileIdentity)).count == 2)
  }

  @Test func duplicateFirefoxPathMetadataProducesOneTargetPair() {
    let browser = firefox(
      profiles: [
        firefoxProfile(path: "/profiles/same", name: "First Name"),
        firefoxProfile(path: "/profiles/same", name: "Duplicate Name"),
      ])

    let result = BrowserCatalog.reconcile(discovered: [browser], with: .initial)

    #expect(result.targets.count == 4)
    #expect(Set(result.targets.map(\.id)).count == 4)
    #expect(
      Set(result.targets.compactMap(\.profileIdentity))
        == [FirefoxProfileIdentity.identifier(for: URL(fileURLWithPath: "/profiles/same"))]
    )
  }

  @Test func duplicateFirefoxPathMetadataPreservesCanonicalDefaultMarker() {
    let path = URL(fileURLWithPath: "/profiles/same", isDirectory: true).standardizedFileURL
    let identity = FirefoxProfileIdentity.identifier(for: path)
    let browser = firefox(
      profiles: [
        DiscoveredProfile(
          identifier: identity,
          displayName: "A Compatibility Entry",
          directoryURL: path,
          launchIdentifier: "A Compatibility Entry"
        ),
        DiscoveredProfile(
          identifier: identity,
          displayName: "Z Install Default",
          directoryURL: path,
          launchIdentifier: "Z Install Default",
          isDefault: true
        ),
      ])

    let result = BrowserCatalog.reconcile(discovered: [browser], with: .initial)

    #expect(result.targets.count == 2)
    #expect(result.targets.allSatisfy { $0.profileIdentity == nil })
  }





  @Test func unprofiledManualChromiumTargetStaysAvailableWhenProfilesExist() throws {
    let manual = unprofiledManualTarget(browserID: "com.google.Chrome")
    let browser = chrome(profileID: "Profile 1", profileName: "Work")
    let existing = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [browser.application],
      targets: [manual]
    )

    let result = BrowserCatalog.reconcile(discovered: [browser], with: existing)

    #expect(try #require(result.targets.first { $0.id == manual.id }).availability == .available)
  }

  @Test func unprofiledManualFirefoxTargetStaysAvailableWhenProfilesExist() throws {
    let manual = unprofiledManualTarget(browserID: "org.mozilla.firefox")
    let browser = firefox(profilePath: URL(fileURLWithPath: "/profiles/work"), profileName: "Work")
    let existing = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [browser.application],
      targets: [manual]
    )

    let result = BrowserCatalog.reconcile(discovered: [browser], with: existing)

    #expect(try #require(result.targets.first { $0.id == manual.id }).availability == .available)
  }

  @Test func firefoxDisappearanceMarksNormalPrivateAndManualTargetsUnavailable() throws {
    let path = URL(fileURLWithPath: "/profiles/work", isDirectory: true).standardizedFileURL
    let initial = BrowserCatalog.reconcile(
      discovered: [firefox(profilePath: path, profileName: "Work")],
      with: .initial
    )
    let manual = RouteTarget(
      id: "manual-firefox",
      browserID: "org.mozilla.firefox",
      label: "Pinned",
      profileIdentifier: "Work",
      profileDisplayName: "Work",
      profileIdentity: FirefoxProfileIdentity.identifier(for: path),
      mode: .normal,
      isEnabled: true,
      sortOrder: 20,
      origin: .manual,
      availability: .available
    )
    let existing = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: initial.browsers,
      targets: initial.targets + [manual]
    )

    let result = BrowserCatalog.reconcile(
      discovered: [firefox(profiles: [])],
      with: existing
    )

    let profileIdentity = FirefoxProfileIdentity.identifier(for: path)
    let profiledTargets = result.targets.filter { $0.profileIdentity == profileIdentity }
    #expect(profiledTargets.count == 3)
    #expect(profiledTargets.allSatisfy { $0.availability == .unavailable })
    #expect(result.targets.contains { $0.mode == .normal && $0.origin == .detected })
    #expect(result.targets.contains { $0.mode == .private && $0.origin == .detected })
  }

  @Test func firefoxManualTargetUpdatesLaunchSelectorAfterProfileRename() throws {
    let path = URL(fileURLWithPath: "/profiles/work", isDirectory: true).standardizedFileURL
    let manual = RouteTarget(
      id: "manual-firefox",
      browserID: "org.mozilla.firefox",
      label: "Pinned",
      profileIdentifier: "Old Name",
      profileDisplayName: "Old Name",
      profileIdentity: FirefoxProfileIdentity.identifier(for: path),
      mode: .private,
      isEnabled: false,
      sortOrder: 20,
      origin: .manual,
      availability: .available
    )
    let existing = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [firefox(profilePath: path, profileName: "Old Name").application],
      targets: [manual]
    )

    let result = BrowserCatalog.reconcile(
      discovered: [firefox(profilePath: path, profileName: "New Name")],
      with: existing
    )
    let updated = try #require(result.targets.first { $0.id == manual.id })

    #expect(updated.profileIdentifier == "New Name")
    #expect(updated.profileDisplayName == "New Name")
    #expect(updated.profileIdentity == FirefoxProfileIdentity.identifier(for: path))
    #expect(updated.profileLaunchPath == path.path)
    #expect(updated.label == "Pinned")
    #expect(!updated.isEnabled)
  }




  @Test func firefoxProfileTargetsBecomeUnavailableWithoutAuthoritativeLaunchPaths() throws {
    let browser = firefox(
      profiles: [
        firefoxProfile(path: "/profiles/one", name: "Same Name"),
        firefoxProfile(path: "/profiles/two", name: "Same Name"),
      ]
    )
    let initial = BrowserCatalog.reconcile(discovered: [browser], with: .initial)
    let detectedNormal = try #require(
      initial.targets.first {
        $0.profileIdentity != nil && $0.mode == .normal
      })
    let manual = RouteTarget(
      id: "manual-firefox-uuid",
      browserID: detectedNormal.applicationID,
      label: "Pinned",
      profileIdentifier: detectedNormal.profileIdentifier,
      profileDisplayName: detectedNormal.profileDisplayName,
      profileIdentity: detectedNormal.profileIdentity,
      profileLaunchPath: detectedNormal.profileLaunchPath,
      mode: .normal,
      isEnabled: true,
      sortOrder: 50,
      origin: .manual,
      availability: .available
    )
    let persisted = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: initial.browsers,
      targets: initial.targets + [manual]
    )
    let decoded = try JSONDecoder().decode(
      PickViaConfig.self,
      from: JSONEncoder().encode(persisted)
    )

    let unavailable = BrowserCatalog.reconcile(
      discovered: [firefox(profiles: [], metadataStatus: .metadataDamaged)],
      with: decoded
    )
    let profiled = unavailable.targets.filter { $0.profileIdentity != nil }

    #expect(profiled.count == 5)
    #expect(profiled.allSatisfy { $0.availability == .unavailable })
    #expect(profiled.allSatisfy { $0.profileLaunchPath == nil })
    #expect(profiled.first { $0.id == manual.id }?.origin == .manual)
  }











  @Test(arguments: ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition"])
  func grantedFirefoxPrivateProfileKeepsItsIdentityNextToAnExistingPrivateDefault(bundleID: String) throws {
    let application = capabilityBrowser(bundleIdentifier: bundleID, persistedFamily: .firefox,
      profiles: [], metadataStatus: .loaded, privateModeIsAvailable: true).application
    let directory = URL(filePath: "/profiles/granted-default", directoryHint: .isDirectory)
    let identity = FirefoxProfileIdentity.identifier(for: directory)
    func scan() -> DiscoveredBrowser {
      let profile = DiscoveredProfile(identifier: identity, displayName: "Granted", directoryURL: directory,
        launchIdentifier: "Granted", isDefault: true)
      return DiscoveredBrowser(application: application, profiles: [profile], metadataStatus: .loaded,
        profileMetadataUsesRootOverride: true, privateModeIsAvailable: true, descriptor: nil)
    }
    let named = catalogTarget(browser: application, label: "Keep this profile",
      profileIdentifier: "Granted", profileIdentity: identity, mode: .private, isEnabled: true, sortOrder: 12)
    let canonical = catalogTarget(browser: application, label: "Keep this default",
      profileIdentifier: nil, mode: .private, isEnabled: false, sortOrder: 13)
    let current = PickViaConfig(schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [application], targets: [named, canonical])
    let rescanned = BrowserCatalog.reconcile(discovered: [scan()], with: current)
    let preserved = try #require(rescanned.targets.first { $0.id == named.id })
    #expect(preserved.label == named.label)
    #expect(preserved.sortOrder == named.sortOrder)
    #expect(preserved.isEnabled)
    #expect(rescanned.targets.first { $0.id == canonical.id } == canonical)
  }









  @Test func browserDefaultRemainsAvailableWhenNamedProfilesExist() throws {
    let browser = chrome(profiles: [
      DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)
    ])
    let existing = catalogTarget(
      browser: browser.application, label: "Default", profileIdentifier: nil,
      mode: .normal, isEnabled: true, sortOrder: 0, availability: .unavailable)
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion, applications: [browser.application], targets: [existing])

    let result = BrowserCatalog.reconcile(discovered: [browser], with: config)
    let defaultTarget = try #require(result.targets.first { $0.profileIdentifier == nil })

    #expect(defaultTarget.availability == .available)
  }

  @Test func structuralBrowserLevelTargetRemainsAvailableAcrossMetadataStatuses() throws {
    let statuses: [ProfileMetadataStatus] = [
      .metadataAbsent, .loaded, .metadataDamaged,
    ]
    for family in [BrowserFamily.chromium, .firefox] {
      for status in statuses {
        let browser =
          family == .chromium
          ? chrome(profiles: [], metadataStatus: status)
          : firefox(profiles: [], metadataStatus: status)
        let manual = unprofiledManualTarget(browserID: browser.application.id)
        let config = PickViaConfig(
          schemaVersion: PickViaConfig.currentSchemaVersion, applications: [browser.application], targets: [manual])

        let result = BrowserCatalog.reconcile(discovered: [browser], with: config)
        let reconciled = try #require(result.targets.first { $0.id == manual.id })

        #expect(reconciled.availability == .available)
      }
    }
  }

  @Test func profileDisplayNameOnlyIsNeverTreatedAsBrowserLevel() throws {
    let statuses: [ProfileMetadataStatus] = [
      .metadataAbsent, .loaded, .metadataDamaged,
    ]
    for family in [BrowserFamily.chromium, .firefox] {
      for status in statuses {
        let browser =
          family == .chromium
          ? chrome(profiles: [], metadataStatus: status)
          : firefox(profiles: [], metadataStatus: status)
        let stale = catalogTarget(
          id: "stale-display-name-\(family)-\(status)",
          browser: browser.application,
          label: "Stale Profile",
          profileIdentifier: nil,
          profileDisplayName: "Stale Profile",
          mode: .normal,
          isEnabled: true,
          sortOrder: 20,
          availability: .available
        )
        let config = PickViaConfig(
          schemaVersion: PickViaConfig.currentSchemaVersion, applications: [browser.application], targets: [stale])

        let result = BrowserCatalog.reconcile(discovered: [browser], with: config)
        let reconciled = try #require(result.targets.first { $0.id == stale.id })

        #expect(reconciled.availability == .unavailable)
      }
    }
  }

  @Test func profileLaunchPathOnlyIsNeverTreatedAsBrowserLevel() throws {
    let statuses: [ProfileMetadataStatus] = [
      .metadataAbsent, .loaded, .metadataDamaged,
    ]
    for family in [BrowserFamily.chromium, .firefox] {
      for status in statuses {
        let browser =
          family == .chromium
          ? chrome(profiles: [], metadataStatus: status)
          : firefox(profiles: [], metadataStatus: status)
        let stale = catalogTarget(
          id: "stale-launch-path-\(family)-\(status)",
          browser: browser.application,
          label: "Stale Profile",
          profileIdentifier: nil,
          profileLaunchPath: "/profiles/stale",
          mode: .normal,
          isEnabled: true,
          sortOrder: 20,
          availability: .available
        )
        let config = PickViaConfig(
          schemaVersion: PickViaConfig.currentSchemaVersion, applications: [browser.application], targets: [stale])

        let result = BrowserCatalog.reconcile(discovered: [browser], with: config)
        let reconciled = try #require(result.targets.first { $0.id == stale.id })

        #expect(reconciled.availability == .unavailable)
      }
    }
  }



  @Test func reconcilePreservesUserCustomizationForStableProfileIdentity() {
    let existing = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [],
      targets: [
        target(
          bundleID: "com.google.Chrome",
          profileID: "Profile 1",
          label: "Client Work",
          enabled: false,
          order: 7
        )
      ]
    )
    let discovered = [chrome(profileID: "Profile 1", profileName: "Work")]

    let result = BrowserCatalog.reconcile(discovered: discovered, with: existing)

    #expect(result.targets.count == 4)
    let normal = result.targets.first { $0.profileIdentity == "Profile 1" && $0.mode == .normal }
    #expect(normal?.label == "Client Work")
    #expect(normal?.isEnabled == false)
    #expect(normal?.sortOrder == 7)
    #expect(normal?.profileDisplayName == "Work")
    #expect(normal?.availability == .available)
    #expect(
      result.targets.first { $0.profileIdentity == "Profile 1" && $0.mode == .private }?.isEnabled
        == false)
  }

  @Test func reconcileMarksDisappearedProfileUnavailableWithoutSubstitution() {
    let disappeared = target(
      bundleID: "com.google.Chrome",
      profileID: "Profile 2",
      label: "Old Project",
      enabled: true,
      order: 3
    )
    let existing = PickViaConfig(schemaVersion: PickViaConfig.currentSchemaVersion, applications: [], targets: [disappeared])

    let result = BrowserCatalog.reconcile(
      discovered: [chrome(profileID: "Profile 1", profileName: "Work")],
      with: existing
    )

    let missing = result.targets.first { $0.id == disappeared.id }
    #expect(missing?.label == "Old Project")
    #expect(missing?.isEnabled == true)
    #expect(missing?.sortOrder == 3)
    #expect(missing?.availability == .unavailable)
    #expect(missing?.profileIdentifier == "Profile 2")
  }


  @Test(arguments: safariNormalOnlyBrowserExpectations)
  func safariEditionsIgnoreUnverifiedProfileAndPrivateEvidence(
    _ expectation: FailClosedBrowserExpectation
  ) {
    let discovered = capabilityBrowser(
      bundleIdentifier: expectation.bundleIdentifier,
      persistedFamily: expectation.family,
      profiles: [
        DiscoveredProfile(
          identifier: "PickVia E2E",
          displayName: "PickVia E2E",
          directoryURL: nil
        )
      ],
      metadataStatus: .loaded,
      privateModeIsAvailable: true
    )

    let result = BrowserCatalog.reconcile(discovered: [discovered], with: .initial)

    #expect(result.targets.count == 1)
    #expect(result.targets[0].applicationID == expectation.bundleIdentifier)
    #expect(result.targets[0].profileIdentifier == nil)
    #expect(result.targets[0].profileIdentity == nil)
    #expect(result.targets[0].mode == .normal)
  }

  @Test func targetGenerationUsesDescriptorCapabilitiesRatherThanPersistedFamilyName() {
    let profile = DiscoveredProfile(
      identifier: "Profile 1",
      displayName: "Work",
      directoryURL: URL(fileURLWithPath: "/profiles/work", isDirectory: true)
    )
    let cases: [(DiscoveredBrowser, [(BrowserMode, String?)])] = [
      (
        capabilityBrowser(
          bundleIdentifier: "com.operasoftware.Opera",
          persistedFamily: .safari,
          profiles: [],
          metadataStatus: .notApplicable,
          privateModeIsAvailable: false
        ),
        [(.normal, nil)]
      ),
      (
        capabilityBrowser(
          bundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
          persistedFamily: .safari,
          profiles: [],
          metadataStatus: .notApplicable,
          privateModeIsAvailable: true
        ),
        [(.normal, nil), (.private, nil)]
      ),
      (
        capabilityBrowser(
          bundleIdentifier: "com.google.Chrome",
          persistedFamily: .safari,
          profiles: [profile],
          metadataStatus: .loaded,
          privateModeIsAvailable: false
        ),
        [(.normal, nil), (.normal, "Profile 1")]
      ),
      (
        capabilityBrowser(
          bundleIdentifier: "com.google.Chrome",
          persistedFamily: .safari,
          profiles: [profile],
          metadataStatus: .loaded,
          privateModeIsAvailable: true
        ),
        [(.normal, nil), (.private, nil), (.normal, "Profile 1"), (.private, "Profile 1")]
      ),
    ]

    for (browser, expectedShapes) in cases {
      let result = BrowserCatalog.reconcile(discovered: [browser], with: .initial)
      let shapes = result.targets.map { ($0.mode, $0.profileIdentity) }
      #expect(shapes.count == expectedShapes.count)
      for expected in expectedShapes {
        #expect(shapes.contains { $0 == expected })
      }
      #expect(result.targets.filter { $0.mode == .private && $0.profileIdentity != nil }
        .allSatisfy { !$0.isEnabled })
    }
  }

  @Test(arguments: ["com.google.Chrome", "org.mozilla.firefox"])
  func fileBackedStrategiesFailClosedPerMetadataState(bundleIdentifier: String) throws {
    let descriptor = try #require(
      BrowserDescriptor.descriptor(forBundleIdentifier: bundleIdentifier)
    )
    let profileIdentity =
      bundleIdentifier == "org.mozilla.firefox"
      ? FirefoxProfileIdentity.identifier(for: URL(filePath: "/synthetic/profiles/missing"))
      : "Profile Missing"
    let stalePath = "/synthetic/profiles/missing"
    let stale = RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: bundleIdentifier,
        profileIdentifier: profileIdentity,
        mode: .normal
      ),
      browserID: bundleIdentifier,
      label: "Missing profile",
      profileIdentifier: bundleIdentifier == "org.mozilla.firefox" ? "Missing" : profileIdentity,
      profileDisplayName: "Missing",
      profileIdentity: profileIdentity,
      profileLaunchPath: stalePath,
      mode: .normal,
      isEnabled: true,
      sortOrder: 8,
      origin: .detected,
      availability: .available,
      validationError: "Synthetic profile metadata warning"
    )
    let application = RoutedApplication(
      id: bundleIdentifier,
      family: descriptor.family,
      displayName: descriptor.displayName,
      bundleIdentifier: bundleIdentifier,
      applicationURL: URL(fileURLWithPath: "/Applications/\(descriptor.displayName).app"),
      executableURL: nil,
      isAvailable: true
    )

    for status in [
      ProfileMetadataStatus.metadataAbsent,
      .metadataDamaged,
    ] {
      let browser = DiscoveredBrowser(
        application: application,
        profiles: [],
        metadataStatus: status,
        privateModeIsAvailable: true
      )
      let result = BrowserCatalog.reconcile(
        discovered: [browser],
        with: PickViaConfig(
          schemaVersion: PickViaConfig.currentSchemaVersion,
          applications: [application],
          targets: [stale]
        )
      )

      let browserLevel = result.targets.filter {
        $0.profileIdentity == nil && $0.profileIdentifier == nil
      }
      #expect(Set(browserLevel.map(\.mode)) == [.normal, .private])
      #expect(browserLevel.allSatisfy { $0.availability == .available })
      let preserved = try #require(result.targets.first { $0.id == stale.id })
      #expect(preserved.availability == .unavailable)
      #expect(preserved.profileLaunchPath == stalePath)
      #expect(preserved.validationError == stale.validationError)
    }
  }

  @Test func firefoxEditionsSharePhysicalRootWithoutSharingApplicationsOrTargetIDs() throws {
    let profileURL = URL(
      fileURLWithPath: "/synthetic/Library/Application Support/Firefox/Profiles/pickvia-e2e",
      isDirectory: true
    )
    let profile = DiscoveredProfile(
      identifier: FirefoxProfileIdentity.identifier(for: profileURL),
      displayName: "PickVia E2E",
      directoryURL: profileURL,
      launchIdentifier: "PickVia E2E"
    )
    let bundleIdentifiers = [
      "org.mozilla.firefox",
      "org.mozilla.firefoxdeveloperedition",
      "org.mozilla.nightly",
    ]
    let browsers = bundleIdentifiers.map { bundleIdentifier in
      capabilityBrowser(
        bundleIdentifier: bundleIdentifier,
        persistedFamily: .firefox,
        profiles: [profile],
        metadataStatus: .loaded,
        privateModeIsAvailable: true
      )
    }

    let result = BrowserCatalog.reconcile(discovered: browsers, with: .initial)
    let profiled = result.targets.filter { $0.profileIdentity == profile.identifier }

    #expect(Set(result.browsers.map(\.id)) == Set(bundleIdentifiers))
    #expect(profiled.count == 5)
    #expect(Set(profiled.map(\.applicationID)) == Set(bundleIdentifiers))
    #expect(Set(profiled.map(\.id)).count == 5)
    for bundleIdentifier in bundleIdentifiers {
      let modes =
        profiled
        .filter { $0.applicationID == bundleIdentifier }
        .map(\.mode.rawValue)
        .sorted()
      #expect(modes == (bundleIdentifier == "org.mozilla.nightly" ? ["normal"] : ["normal", "private"]))
    }
  }

  @Test func profileDisappearancePreservesTransientEvidenceAndReappearanceRefreshesIt() throws {
    let oldPath = "/synthetic/chrome/old-profile"
    let newPath = URL(fileURLWithPath: "/synthetic/chrome/new-profile", isDirectory: true)
    let stale = RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: "com.google.Chrome",
        profileIdentifier: "Profile 9",
        mode: .normal
      ),
      browserID: "com.google.Chrome",
      label: "Pinned work",
      profileIdentifier: "Profile 9",
      profileDisplayName: "Work",
      profileIdentity: "Profile 9",
      profileLaunchPath: oldPath,
      mode: .normal,
      isEnabled: true,
      sortOrder: 6,
      origin: .manual,
      availability: .available,
      validationError: "Transient synthetic warning"
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome(profiles: []).application],
      targets: [stale]
    )

    let disappeared = BrowserCatalog.reconcile(
      discovered: [chrome(profileID: "Profile 1", profileName: "Other")],
      with: config
    )
    let missing = try #require(disappeared.targets.first { $0.id == stale.id })
    #expect(missing.availability == .unavailable)
    #expect(missing.profileLaunchPath == oldPath)
    #expect(missing.validationError == stale.validationError)

    let reappeared = BrowserCatalog.reconcile(
      discovered: [
        chrome(profiles: [
          DiscoveredProfile(
            identifier: "Profile 9",
            displayName: "Work renamed",
            directoryURL: newPath
          )
        ])
      ],
      with: disappeared
    )
    let recovered = try #require(reappeared.targets.first { $0.id == stale.id })
    #expect(recovered.availability == .available)
    #expect(recovered.profileLaunchPath == newPath.standardizedFileURL.path)
    #expect(recovered.validationError == nil)
  }

  @Test func reconcileKeepsManualTargetAvailableWhenBrowserAndProfileStillExist() throws {
    let manual = manualTarget(profileID: "Profile 1", availability: .unavailable)
    let existing = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome(profileID: "Profile 1", profileName: "Work").application],
      targets: [manual]
    )

    let result = BrowserCatalog.reconcile(
      discovered: [chrome(profileID: "Profile 1", profileName: "Renamed by Browser")],
      with: existing
    )

    let reconciled = try #require(result.targets.first { $0.id == manual.id })
    #expect(reconciled.label == manual.label)
    #expect(reconciled.profileIdentifier == manual.profileIdentifier)
    #expect(reconciled.profileDisplayName == manual.profileDisplayName)
    #expect(reconciled.mode == manual.mode)
    #expect(reconciled.isEnabled == manual.isEnabled)
    #expect(reconciled.sortOrder == manual.sortOrder)
    #expect(reconciled.origin == .manual)
    #expect(reconciled.availability == .available)
  }

  @Test func reconcileMarksManualTargetUnavailableWhenProfileDisappears() throws {
    let manual = manualTarget(profileID: "Profile 2", availability: .available)
    let existing = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome(profileID: "Profile 1", profileName: "Work").application],
      targets: [manual]
    )

    let result = BrowserCatalog.reconcile(
      discovered: [chrome(profileID: "Profile 1", profileName: "Work")],
      with: existing
    )

    let reconciled = try #require(result.targets.first { $0.id == manual.id })
    #expect(reconciled.availability == .unavailable)
    #expect(reconciled.profileIdentifier == "Profile 2")
    #expect(reconciled.label == manual.label)
  }

  @Test func pruneUnavailableRemovesMissingProfilesManualTargetsAndUninstalledBrowsers() throws {
    let installedChrome = chrome(profileID: "Profile 1", profileName: "Work")
    let uninstalledEdge = RoutedApplication(
      id: "com.microsoft.edgemac",
      family: .chromium,
      displayName: "Microsoft Edge",
      bundleIdentifier: "com.microsoft.edgemac",
      applicationURL: URL(fileURLWithPath: "/Applications/Microsoft Edge.app"),
      executableURL: nil,
      isAvailable: false
    )
    let dualApp = RoutedApplication(
      id: "org.mozilla.firefox",
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      capabilities: [.browser(family: .firefox, isAvailable: false), .mail(isAvailable: true)],
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      browserExecutableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox")
    )
    let availableChromeTarget = RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: installedChrome.application.id,
        profileIdentifier: "Profile 1",
        mode: .normal
      ),
      browserID: installedChrome.application.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      profileIdentity: "Profile 1",
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let missingDetectedProfile = RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: installedChrome.application.id,
        profileIdentifier: "Profile 2",
        mode: .normal
      ),
      browserID: installedChrome.application.id,
      label: "Missing Detected",
      profileIdentifier: "Profile 2",
      profileDisplayName: "Missing Detected",
      profileIdentity: "Profile 2",
      mode: .normal,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .unavailable
    )
    let missingManual = manualTarget(profileID: "Profile 9", availability: .unavailable)
    let edgeTarget = RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: uninstalledEdge.id,
        profileIdentifier: nil,
        mode: .normal
      ),
      browserID: uninstalledEdge.id,
      label: "Microsoft Edge",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 3,
      origin: .detected,
      availability: .unavailable
    )
    let mailTarget = RouteTarget(
      id: RouteTarget.mailID(bundleIdentifier: dualApp.bundleIdentifier),
      applicationID: dualApp.id,
      label: "Firefox Mail",
      isEnabled: true,
      sortOrder: 4,
      origin: .detected,
      availability: .available,
      capability: .mail
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [installedChrome.application, uninstalledEdge, dualApp],
      targets: [
        availableChromeTarget,
        missingDetectedProfile,
        missingManual,
        edgeTarget,
        mailTarget,
      ]
    )

    let pruned = BrowserCatalog.pruneUnavailable(
      from: config,
      authoritativeScan: BrowserScanResult(browsers: [installedChrome])
    )

    #expect(pruned.removedTargetIDs == [missingDetectedProfile.id, missingManual.id, edgeTarget.id])
    #expect(pruned.removedBrowserIDs == [uninstalledEdge.id, dualApp.id])
    // 3 removed targets + dualApp (which had 0 web targets removed); uninstalledEdge had edgeTarget counted.
    #expect(pruned.removedItemCount == 4)
    #expect(pruned.config.targets.map(\.id) == [availableChromeTarget.id, mailTarget.id])
    #expect(pruned.config.browsers.map(\.id) == [installedChrome.application.id])
    let preservedDual = try #require(pruned.config.applications.first { $0.id == dualApp.id })
    #expect(preservedDual.capabilities == [.mail(isAvailable: true)])
    #expect(preservedDual.browserExecutableURL == nil)
  }

  @Test func pruneUnavailableProtectsDamagedMetadataAndPreservedBrowsers() throws {
    let damagedChrome = DiscoveredBrowser(
      application: chrome(profileID: "Profile 1", profileName: "Work").application,
      profiles: [],
      metadataStatus: .metadataDamaged
    )
    let safari = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let damagedChromeTarget = RouteTarget(
      id: "chrome-missing",
      browserID: damagedChrome.application.id,
      label: "Damaged",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .unavailable
    )
    let safariTarget = RouteTarget(
      id: "safari-missing",
      browserID: safari.id,
      label: "Safari Work",
      profileIdentifier: "NewWorkWindow?isDefaultProfile=false",
      profileDisplayName: "Work",
      mode: .normal,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .unavailable
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [damagedChrome.application, safari],
      targets: [damagedChromeTarget, safariTarget]
    )

    let pruned = BrowserCatalog.pruneUnavailable(
      from: config,
      authoritativeScan: BrowserScanResult(browsers: [damagedChrome]),
      preservingBrowserIDs: [safari.id]
    )

    #expect(pruned.removedTargetIDs.isEmpty)
    #expect(pruned.removedBrowserIDs.isEmpty)
    #expect(pruned.removedItemCount == 0)
    #expect(pruned.config == config)
  }

  @Test func permissionDeniedErrorsClassifyAsAccessDeniedAndPreserveTargets() throws {
    let localStateURL = URL(
      fileURLWithPath: "/home/Library/Application Support/Google/Chrome/Local State")
    let nestedPermError = NSError(
      domain: NSCocoaErrorDomain,
      code: CocoaError.fileReadUnknown.rawValue,
      userInfo: [NSUnderlyingErrorKey: POSIXError(.EPERM)]
    )
    for error in [POSIXError(.EPERM) as any Error, POSIXError(.EACCES), nestedPermError] {
      let catalog = BrowserCatalog(
        descriptors: [chromeDescriptor],
        applicationLocator: StubApplicationLocator(applications: [
          "com.google.Chrome": URL(fileURLWithPath: "/Applications/Google Chrome.app")
        ]),
        fileSystem: DiscoveryFileSystem(files: [:], readErrors: [localStateURL: error]),
        homeDirectory: URL(fileURLWithPath: "/home", isDirectory: true)
      )
      let scan = catalog.scanResult()
      #expect(scan.browsers.first?.metadataStatus == .accessDenied)

      let existingTarget = RouteTarget(
        id: "chrome-work",
        browserID: "com.google.Chrome",
        label: "Work",
        profileIdentifier: "Profile 1",
        profileDisplayName: "Work",
        profileIdentity: "Profile 1",
        mode: .normal,
        isEnabled: true,
        sortOrder: 0,
        origin: .detected,
        availability: .available
      )
      let existingConfig = PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion,
        applications: [chrome(profileID: "Profile 1", profileName: "Work").application],
        targets: [existingTarget]
      )
      let reconciled = BrowserCatalog.reconcile(discovered: scan.browsers, with: existingConfig)
      #expect(reconciled.targets.first { $0.id == existingTarget.id }?.availability == .unavailable)

      let pruned = BrowserCatalog.pruneUnavailable(from: reconciled, authoritativeScan: scan)
      #expect(pruned.removedTargetIDs.isEmpty)
      #expect(pruned.config.targets.contains { $0.id == existingTarget.id })
    }
  }

  @Test func reconcilePreservesSavedBrowserOrderAcrossRescansAndAppendsNewBrowsers() {
    let safariApp = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let chromeApp = chrome(profiles: []).application
    let firefoxApp = firefox(profiles: []).application
    let edgeApp = RoutedApplication(
      id: "com.microsoft.edgemac",
      family: .chromium,
      displayName: "Microsoft Edge",
      bundleIdentifier: "com.microsoft.edgemac",
      applicationURL: URL(fileURLWithPath: "/Applications/Microsoft Edge.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"),
      isAvailable: true
    )
    let braveApp = RoutedApplication(
      id: "com.brave.Browser",
      family: .chromium,
      displayName: "Brave Browser",
      bundleIdentifier: "com.brave.Browser",
      applicationURL: URL(fileURLWithPath: "/Applications/Brave Browser.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser"),
      isAvailable: true
    )
    let mailApp = RoutedApplication(
      id: "com.apple.mail",
      displayName: "Mail",
      bundleIdentifier: "com.apple.mail",
      capabilities: [.mail(isAvailable: true)],
      applicationURL: URL(fileURLWithPath: "/System/Applications/Mail.app")
    )

    // Saved config has custom browser order (opposite BrowserDescriptor.supported) plus an interleaved mail-only app.
    let savedConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [firefoxApp, mailApp, chromeApp, edgeApp, safariApp],
      targets: []
    )
    let discoveredFirstScan = [
      DiscoveredBrowser(application: safariApp, profiles: []),
      DiscoveredBrowser(application: chromeApp, profiles: []),
      DiscoveredBrowser(application: braveApp, profiles: []),
      DiscoveredBrowser(application: firefoxApp, profiles: []),
    ]

    let afterFirstRescan = BrowserCatalog.reconcile(
      discovered: discoveredFirstScan,
      with: savedConfig
    )
    #expect(
      afterFirstRescan.applications.map(\.id) == [
        firefoxApp.id,
        mailApp.id,
        chromeApp.id,
        edgeApp.id,
        safariApp.id,
        braveApp.id,
      ]
    )
    #expect(
      afterFirstRescan.browsers.map(\.id) == [
        firefoxApp.id,
        chromeApp.id,
        edgeApp.id,
        safariApp.id,
        braveApp.id,
      ]
    )
    #expect(afterFirstRescan.browsers.first { $0.id == edgeApp.id }?.isAvailable == false)
    #expect(afterFirstRescan.browsers.first { $0.id == braveApp.id }?.isAvailable == true)

    // When Edge is reinstalled on a subsequent scan, it stays in its saved position and becomes available again.
    let afterEdgeReturns = BrowserCatalog.reconcile(
      discovered: discoveredFirstScan + [DiscoveredBrowser(application: edgeApp, profiles: [])],
      with: afterFirstRescan
    )
    #expect(
      afterEdgeReturns.browsers.map(\.id) == [
        firefoxApp.id,
        chromeApp.id,
        edgeApp.id,
        safariApp.id,
        braveApp.id,
      ]
    )
    #expect(afterEdgeReturns.browsers.first { $0.id == edgeApp.id }?.isAvailable == true)
  }

}

private struct UnusedCatalogDuckDuckGoRouter: DuckDuckGoRouting {
  func open(url: URL, applicationURL: URL, mode: BrowserMode) async throws -> Int32 {
    throw LaunchFailure(message: "Unexpected DuckDuckGo routing in a discovery test.")
  }
}

struct ProfileEditionExpectation: Sendable {
  let bundleIdentifier: String
  let family: BrowserFamily
  let applicationName: String
  let profileRoot: String
  let requiredMarker: String
  let fixtureName: String
}

struct FailClosedBrowserExpectation: Sendable {
  let bundleIdentifier: String
  let family: BrowserFamily
  let displayName: String
}

private let failClosedBrowserExpectations: [FailClosedBrowserExpectation] = [
  FailClosedBrowserExpectation(
    bundleIdentifier: "com.operasoftware.Opera", family: .opera, displayName: "Opera"),
  FailClosedBrowserExpectation(
    bundleIdentifier: "company.thebrowser.Browser", family: .arc, displayName: "Arc"),
  FailClosedBrowserExpectation(
    bundleIdentifier: "com.kagi.kagimacOS", family: .orion, displayName: "Orion"),
]

private let safariNormalOnlyBrowserExpectations: [FailClosedBrowserExpectation] = [
  FailClosedBrowserExpectation(
    bundleIdentifier: "com.apple.SafariTechnologyPreview", family: .safari,
    displayName: "Safari Technology Preview"),
]

private func failClosedBrowser(
  _ expectation: FailClosedBrowserExpectation
) -> DiscoveredBrowser {
  DiscoveredBrowser(
    application: RoutedApplication(
      id: expectation.bundleIdentifier,
      family: expectation.family,
      displayName: expectation.displayName,
      bundleIdentifier: expectation.bundleIdentifier,
      applicationURL: URL(
        fileURLWithPath: "/Applications/\(expectation.displayName).app",
        isDirectory: true
      ),
      executableURL: nil,
      isAvailable: true
    ),
    profiles: [],
    metadataStatus: .notApplicable,
    privateModeIsAvailable: false
  )
}

private func capabilityBrowser(
  bundleIdentifier: String,
  persistedFamily: BrowserFamily,
  profiles: [DiscoveredProfile],
  metadataStatus: ProfileMetadataStatus,
  privateModeIsAvailable: Bool
) -> DiscoveredBrowser {
  let descriptor = BrowserDescriptor.descriptor(forBundleIdentifier: bundleIdentifier)!
  return DiscoveredBrowser(
    application: RoutedApplication(
      id: bundleIdentifier,
      family: persistedFamily,
      displayName: descriptor.displayName,
      bundleIdentifier: bundleIdentifier,
      applicationURL: URL(fileURLWithPath: "/Applications/\(descriptor.displayName).app"),
      executableURL: nil,
      isAvailable: true
    ),
    profiles: profiles,
    metadataStatus: metadataStatus,
    privateModeIsAvailable: privateModeIsAvailable
  )
}

private let profileEditionExpectations: [ProfileEditionExpectation] = [
  chromiumProfileEdition(
    "com.google.Chrome", "Google Chrome", "Library/Application Support/Google/Chrome"),
  chromiumProfileEdition(
    "com.google.Chrome.beta", "Google Chrome Beta",
    "Library/Application Support/Google/Chrome Beta"),
  chromiumProfileEdition(
    "com.google.Chrome.dev", "Google Chrome Dev",
    "Library/Application Support/Google/Chrome Dev"),
  chromiumProfileEdition(
    "com.google.Chrome.canary", "Google Chrome Canary",
    "Library/Application Support/Google/Chrome Canary"),
  chromiumProfileEdition(
    "org.chromium.Chromium", "Chromium", "Library/Application Support/Chromium"),
  chromiumProfileEdition(
    "net.imput.helium", "Helium", "Library/Application Support/net.imput.helium"),
  chromiumProfileEdition(
    "com.microsoft.edgemac", "Microsoft Edge",
    "Library/Application Support/Microsoft Edge"),
  chromiumProfileEdition(
    "com.microsoft.edgemac.Beta", "Microsoft Edge Beta",
    "Library/Application Support/Microsoft Edge Beta"),
  chromiumProfileEdition(
    "com.microsoft.edgemac.Dev", "Microsoft Edge Dev",
    "Library/Application Support/Microsoft Edge Dev"),
  chromiumProfileEdition(
    "com.microsoft.edgemac.Canary", "Microsoft Edge Canary",
    "Library/Application Support/Microsoft Edge Canary"),
  chromiumProfileEdition(
    "com.brave.Browser", "Brave Browser",
    "Library/Application Support/BraveSoftware/Brave-Browser"),
  chromiumProfileEdition(
    "com.brave.Browser.beta", "Brave Browser Beta",
    "Library/Application Support/BraveSoftware/Brave-Browser-Beta"),
  chromiumProfileEdition(
    "com.brave.Browser.nightly", "Brave Browser Nightly",
    "Library/Application Support/BraveSoftware/Brave-Browser-Nightly"),
  chromiumProfileEdition(
    "com.brave.Browser.origin", "Brave Origin",
    "Library/Application Support/BraveSoftware/Brave-Origin"),
  chromiumProfileEdition(
    "com.brave.Browser.origin.beta", "Brave Origin Beta",
    "Library/Application Support/BraveSoftware/Brave-Origin-Beta"),
  chromiumProfileEdition(
    "com.brave.Browser.origin.nightly", "Brave Origin Nightly",
    "Library/Application Support/BraveSoftware/Brave-Origin-Nightly"),
  chromiumProfileEdition(
    "ai.perplexity.comet", "Comet",
    "Library/Application Support/Comet"),
  chromiumProfileEdition(
    "com.vivaldi.Vivaldi", "Vivaldi", "Library/Application Support/Vivaldi"),
  chromiumProfileEdition(
    "com.vivaldi.Vivaldi.snapshot", "Vivaldi Snapshot",
    "Library/Application Support/Vivaldi Snapshot"),
  firefoxProfileEdition("org.mozilla.firefox", "Firefox"),
  firefoxProfileEdition("org.mozilla.firefoxdeveloperedition", "Firefox Developer Edition"),
  firefoxProfileEdition("org.mozilla.nightly", "Firefox Nightly"),
  firefoxProfileEdition("app.zen-browser.zen", "Zen", root: "Library/Application Support/zen"),
]

private func chromiumProfileEdition(
  _ bundleIdentifier: String,
  _ applicationName: String,
  _ profileRoot: String
) -> ProfileEditionExpectation {
  ProfileEditionExpectation(
    bundleIdentifier: bundleIdentifier,
    family: .chromium,
    applicationName: applicationName,
    profileRoot: profileRoot,
    requiredMarker: "Local State",
    fixtureName: "chromium-local-state.json"
  )
}

private func firefoxProfileEdition(
  _ bundleIdentifier: String,
  _ applicationName: String,
  root: String = "Library/Application Support/Firefox"
) -> ProfileEditionExpectation {
  ProfileEditionExpectation(
    bundleIdentifier: bundleIdentifier,
    family: .firefox,
    applicationName: applicationName,
    profileRoot: root,
    requiredMarker: "profiles.ini",
    fixtureName: "firefox-profiles.ini"
  )
}

private func chrome(profileID: String, profileName: String) -> DiscoveredBrowser {
  chrome(
    profiles: [
      DiscoveredProfile(identifier: profileID, displayName: profileName, directoryURL: nil)
    ])
}

private let chromeDescriptor = BrowserDescriptor.supported.first {
  $0.bundleIdentifier == "com.google.Chrome"
}!

private let firefoxDescriptor = BrowserDescriptor.supported.first {
  $0.bundleIdentifier == "org.mozilla.firefox"
}!

private let duckDuckGoDescriptor = BrowserDescriptor.supported.first {
  $0.bundleIdentifier == DuckDuckGoBuildCompatibilityChecker.bundleIdentifier
}!

private func profilePrivateDescriptor(
  _ descriptor: BrowserDescriptor
) -> BrowserDescriptor {
  BrowserDescriptor(
    bundleIdentifier: descriptor.bundleIdentifier,
    family: descriptor.family,
    displayName: descriptor.displayName,
    profileStrategy: descriptor.profileStrategy,
    launchStrategy: descriptor.launchStrategy,
    privateStrategy: descriptor.privateStrategy,
    routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
      normal: descriptor.routeCapabilityPolicy.normal,
      browserPrivate: descriptor.routeCapabilityPolicy.browserPrivate,
      profile: descriptor.routeCapabilityPolicy.profile,
      profilePrivate: true
    )
  )
}

private func duckDuckGoCatalog(
  applicationURL: URL,
  compatibility: DuckDuckGoBuildCompatibility,
  fileSystem: any FileSystem = DiscoveryFileSystem(files: [:])
) -> BrowserCatalog {
  BrowserCatalog(
    descriptors: [duckDuckGoDescriptor],
    applicationLocator: StubApplicationLocator(applications: [
      DuckDuckGoBuildCompatibilityChecker.bundleIdentifier: applicationURL
    ]),
    fileSystem: fileSystem,
    duckDuckGoCompatibilityChecker: StubDuckDuckGoCompatibilityChecker(
      compatibility: compatibility
    )
  )
}

private func duckDuckGoBrowser(privateModeIsAvailable: Bool) -> DiscoveredBrowser {
  DiscoveredBrowser(
    application: RoutedApplication(
      id: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
      family: .duckDuckGo,
      displayName: "DuckDuckGo",
      bundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
      applicationURL: URL(fileURLWithPath: "/Applications/DuckDuckGo.app"),
      executableURL: nil,
      isAvailable: true
    ),
    profiles: [],
    metadataStatus: .notApplicable,
    privateModeIsAvailable: privateModeIsAvailable
  )
}

private func chrome(
  profiles: [DiscoveredProfile],
  metadataStatus: ProfileMetadataStatus = .loaded
) -> DiscoveredBrowser {
  DiscoveredBrowser(
    application: RoutedApplication(
      id: "com.google.Chrome",
      family: .chromium,
      displayName: "Google Chrome",
      bundleIdentifier: "com.google.Chrome",
      applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
      executableURL: URL(
        fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
      isAvailable: true
    ),
    profiles: profiles,
    metadataStatus: metadataStatus,
    descriptor: profilePrivateDescriptor(chromeDescriptor)
  )
}

private func firefox(profilePath: URL, profileName: String) -> DiscoveredBrowser {
  firefox(profiles: [firefoxProfile(path: profilePath.path, name: profileName)])
}

private func firefox(
  profiles: [DiscoveredProfile],
  metadataStatus: ProfileMetadataStatus = .loaded
) -> DiscoveredBrowser {
  DiscoveredBrowser(
    application: RoutedApplication(
      id: "org.mozilla.firefox",
      family: .firefox,
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
      isAvailable: true
    ),
    profiles: profiles,
    metadataStatus: metadataStatus,
    descriptor: profilePrivateDescriptor(firefoxDescriptor)
  )
}

private func firefoxProfile(path: String, name: String) -> DiscoveredProfile {
  let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
  return DiscoveredProfile(
    identifier: FirefoxProfileIdentity.identifier(for: url),
    displayName: name,
    directoryURL: url,
    launchIdentifier: name
  )
}

private func copy(
  _ target: RouteTarget,
  label: String,
  enabled: Bool,
  sortOrder: Int? = nil
) -> RouteTarget {
  RouteTarget(
    id: target.id,
    browserID: target.applicationID,
    label: label,
    profileIdentifier: target.profileIdentifier,
    profileDisplayName: target.profileDisplayName,
    profileIdentity: target.profileIdentity,
    profileLaunchPath: target.profileLaunchPath,
    mode: target.mode,
    isEnabled: enabled,
    sortOrder: sortOrder ?? target.sortOrder,
    origin: target.origin,
    availability: target.availability
  )
}

private func catalogTarget(
  id: RouteTarget.ID? = nil,
  browser: RoutedApplication,
  label: String,
  profileIdentifier: String?,
  profileDisplayName: String? = nil,
  profileIdentity: String? = nil,
  profileLaunchPath: String? = nil,
  mode: BrowserMode,
  isEnabled: Bool,
  sortOrder: Int,
  availability: TargetAvailability = .available
) -> RouteTarget {
  RouteTarget(
    id: id
      ?? BrowserCatalog.targetID(
        bundleIdentifier: browser.bundleIdentifier,
        profileIdentifier: profileIdentity ?? profileIdentifier,
        mode: mode
      ),
    browserID: browser.id,
    label: label,
    profileIdentifier: profileIdentifier,
    profileDisplayName: profileDisplayName,
    profileIdentity: profileIdentity,
    profileLaunchPath: profileLaunchPath,
    mode: mode,
    isEnabled: isEnabled,
    sortOrder: sortOrder,
    origin: .detected,
    availability: availability
  )
}

private func target(
  bundleID: String,
  profileID: String,
  label: String,
  enabled: Bool,
  order: Int
) -> RouteTarget {
  RouteTarget(
    id: BrowserCatalog.targetID(
      bundleIdentifier: bundleID, profileIdentifier: profileID, mode: .normal),
    browserID: bundleID,
    label: label,
    profileIdentifier: profileID,
    profileDisplayName: profileID,
    mode: .normal,
    isEnabled: enabled,
    sortOrder: order,
    origin: .detected,
    availability: .available
  )
}

private func manualTarget(
  profileID: String,
  availability: TargetAvailability
) -> RouteTarget {
  RouteTarget(
    id: "manual-\(profileID)",
    browserID: "com.google.Chrome",
    label: "Pinned Manual",
    profileIdentifier: profileID,
    profileDisplayName: "Pinned Profile",
    mode: .private,
    isEnabled: false,
    sortOrder: 37,
    origin: .manual,
    availability: availability
  )
}

private func unprofiledManualTarget(browserID: String) -> RouteTarget {
  RouteTarget(
    id: "manual-default-\(browserID)",
    browserID: browserID,
    label: "Browser Default",
    profileIdentifier: nil,
    profileDisplayName: nil,
    profileIdentity: nil,
    mode: .normal,
    isEnabled: true,
    sortOrder: 40,
    origin: .manual,
    availability: .unavailable
  )
}

private final class StubApplicationLocator: ApplicationLocating, @unchecked Sendable {
  private let applications: [String: URL]
  private(set) var requestedBundleIdentifiers: [String] = []

  init(applications: [String: URL]) {
    self.applications = applications
  }

  func applicationURL(forBundleIdentifier bundleIdentifier: String) -> URL? {
    requestedBundleIdentifiers.append(bundleIdentifier)
    return applications[bundleIdentifier]
  }

  func matchesBrowserInstallation(at application: URL, bundleIdentifier: String) -> Bool {
    applications[bundleIdentifier]?.standardizedFileURL.resolvingSymlinksInPath().path
      == application.standardizedFileURL.resolvingSymlinksInPath().path
  }
}

private struct StubDuckDuckGoCompatibilityChecker: DuckDuckGoBuildCompatibilityChecking {
  let compatibility: DuckDuckGoBuildCompatibility

  func compatibility(of url: URL) -> DuckDuckGoBuildCompatibility {
    compatibility
  }
}

private final class DiscoveryFileSystem: FileSystem, @unchecked Sendable {
  private let files: [URL: Data]
  private let readErrors: [URL: any Error]
  private(set) var readURLs: [URL] = []

  init(files: [URL: Data], readErrors: [URL: any Error] = [:]) {
    self.files = files
    self.readErrors = readErrors
  }

  func fileExists(at url: URL) -> Bool { files[url] != nil || readErrors[url] != nil }

  func read(from url: URL) throws -> Data {
    readURLs.append(url)
    if let error = readErrors[url] { throw error }
    guard let data = files[url] else { throw CocoaError(.fileNoSuchFile) }
    return data
  }

  func createDirectory(at url: URL) throws {}
  func writeAtomically(_ data: Data, to url: URL) throws {}
  func moveItem(at source: URL, to destination: URL) throws {}
  func replaceItem(at destination: URL, with source: URL) throws {}
}
