import Foundation
import XCTest

@testable import PickViaCore

final class ConfigStoreTests: XCTestCase {
  func testPublishedSafariProfileLoadsIntactWhileSafariPrivateRemainsUnavailable() throws {
    let identifier = "NewWorkWindow?isDefaultProfile=false"
    let profile = RouteTarget(id: "com.apple.Safari|\(identifier)|normal", browserID: validSafari.id,
      label: "Work Safari", profileIdentifier: identifier, profileDisplayName: "Work",
      profileIdentity: identifier, mode: .normal, isEnabled: true, sortOrder: 4,
      origin: .detected, availability: .available)
    let privateTarget = RouteTarget(id: "com.apple.Safari||private", browserID: validSafari.id,
      label: "Safari Private", profileIdentifier: nil, profileDisplayName: nil,
      profileIdentity: nil, mode: .private, isEnabled: true, sortOrder: 5,
      origin: .detected, availability: .available)
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let original = PickViaConfig(
      schemaVersion: 3,
      applications: [validSafari],
      targets: [profile, privateTarget]
    )
    try JSONEncoder().encode(original).write(to: directory.appending(path: "PickViaConfig.json"))
    let loaded = try JSONConfigStore(directory: directory).load()
    let retainedProfile = try XCTUnwrap(loaded.targets.first { $0.id == profile.id })
    XCTAssertEqual(retainedProfile.label, profile.label)
    XCTAssertEqual(retainedProfile.profileIdentifier, identifier)
    XCTAssertEqual(retainedProfile.sortOrder, profile.sortOrder)
    XCTAssertTrue(retainedProfile.isEnabled)
    XCTAssertEqual(retainedProfile.availability, .available)
    XCTAssertNil(retainedProfile.validationError)

    let retainedPrivate = try XCTUnwrap(loaded.targets.first { $0.id == privateTarget.id })
    XCTAssertFalse(retainedPrivate.isEnabled)
    XCTAssertEqual(retainedPrivate.availability, .unavailable)
    XCTAssertNotNil(retainedPrivate.validationError)
  }

  func testLoadOutcomeDistinguishesMissingLoadedAndRecoveredCorruption() throws {
    let missingDirectory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: missingDirectory) }
    let missingStore = JSONConfigStore(directory: missingDirectory)
    XCTAssertEqual(missingStore.loadOutcome(), .missing(.initial))

    try missingStore.save(.initial)
    XCTAssertEqual(missingStore.loadOutcome(), .loaded(.initial))

    let fileURL = missingDirectory.appending(path: "PickViaConfig.json")
    try Data("not json".utf8).write(to: fileURL)
    XCTAssertEqual(missingStore.loadOutcome(), .recoveredCorruption(.initial))
  }

  func testReadFailureIsTypedAndDoesNotPublishDefaults() {
    let store = JSONConfigStore(
      directory: URL(fileURLWithPath: "/virtual/application-support"),
      fileSystem: ReadFailingFileSystem()
    )

    XCTAssertEqual(store.loadOutcome(), .failure(.readFailed))
  }

  func testFutureSchemaIsQuarantinedAndSemanticErrorsSanitizePerEntry() throws {
    let futureSchemaDirectory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: futureSchemaDirectory) }
    let futureFileURL = futureSchemaDirectory.appending(path: "PickViaConfig.json")
    try JSONEncoder().encode(PickViaConfig(schemaVersion: 99, applications: [], targets: []))
      .write(to: futureFileURL)
    XCTAssertEqual(JSONConfigStore(directory: futureSchemaDirectory).loadOutcome(), .recoveredCorruption(.initial))
    XCTAssertFalse(FileManager.default.fileExists(atPath: futureFileURL.path))

    let partiallyCorrupt = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [validChrome, validChrome],
      targets: [
        validTarget,
        validTarget,
        copyTarget(validTarget, id: "blank-label", label: "  "),
        copyTarget(validTarget, id: "mismatch", browserID: "missing-browser"),
        copyTarget(validTarget, id: "bad-profile", profileIdentity: "  "),
      ]
    )
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appending(path: "PickViaConfig.json")
    try JSONEncoder().encode(partiallyCorrupt).write(to: fileURL)
    let outcome = JSONConfigStore(directory: directory).loadOutcome()
    let expectedChrome = RoutedApplication(
      id: validChrome.id,
      displayName: validChrome.displayName,
      bundleIdentifier: validChrome.bundleIdentifier,
      capabilities: validChrome.capabilities,
      applicationURL: URL(fileURLWithPath: "/"),
      browserExecutableURL: nil
    )
    XCTAssertEqual(
      outcome,
      .loaded(
        PickViaConfig(
          schemaVersion: PickViaConfig.currentSchemaVersion,
          applications: [expectedChrome],
          targets: [validTarget]
        )
      )
    )
    XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
  }

  func testLegacyBrowserFamiliesDecodeUnchanged() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let data = Data(
      """
      {
        "schemaVersion": 2,
        "browsers": [
          {
            "id": "com.apple.Safari",
            "family": "safari",
            "displayName": "Safari",
            "bundleIdentifier": "com.apple.Safari",
            "isAvailable": true
          },
          {
            "id": "com.duckduckgo.macos.browser",
            "family": "duckDuckGo",
            "displayName": "DuckDuckGo",
            "bundleIdentifier": "com.duckduckgo.macos.browser",
            "isAvailable": true
          },
          {
            "id": "com.google.Chrome",
            "family": "chromium",
            "displayName": "Google Chrome",
            "bundleIdentifier": "com.google.Chrome",
            "isAvailable": true
          },
          {
            "id": "org.mozilla.firefox",
            "family": "firefox",
            "displayName": "Firefox",
            "bundleIdentifier": "org.mozilla.firefox",
            "isAvailable": true
          }
        ],
        "targets": []
      }
      """.utf8
    )
    try data.write(to: directory.appending(path: "PickViaConfig.json"))

    let loaded = try JSONConfigStore(directory: directory).load()

    XCTAssertEqual(
      loaded.browsers.map(\.family),
      [.safari, .duckDuckGo, .chromium, .firefox]
    )
    XCTAssertEqual(
      loaded.browsers.map(\.id),
      [
        "com.apple.Safari",
        "com.duckduckgo.macos.browser",
        "com.google.Chrome",
        "org.mozilla.firefox",
      ]
    )
  }

  func testNewBrowserFamiliesRoundTripUnchanged() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let applications = [
      channelApplication(
        id: "com.operasoftware.Opera",
        family: .opera,
        displayName: "Opera",
        executableName: nil
      ),
      channelApplication(
        id: "company.thebrowser.Browser",
        family: .arc,
        displayName: "Arc",
        executableName: nil
      ),
      channelApplication(
        id: "com.kagi.kagimacOS",
        family: .orion,
        displayName: "Orion",
        executableName: nil
      ),
    ]
    let targets = applications.enumerated().map { index, application in
      RouteTarget(
        id: BrowserCatalog.targetID(
          bundleIdentifier: application.bundleIdentifier,
          profileIdentifier: nil,
          mode: .normal
        ),
        browserID: application.id,
        label: application.displayName,
        profileIdentifier: nil,
        profileDisplayName: nil,
        mode: .normal,
        isEnabled: true,
        sortOrder: index,
        origin: .detected,
        availability: .available
      )
    }
    let expected = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: applications,
      targets: targets
    )
    let store = JSONConfigStore(directory: directory)

    try store.save(expected)
    let loaded = try store.load()

    XCTAssertEqual(loaded.browsers.map(\.id), expected.browsers.map(\.id))
    XCTAssertEqual(loaded.browsers.map(\.family), [.opera, .arc, .orion])
    XCTAssertEqual(loaded.browsers.map(\.displayName), expected.browsers.map(\.displayName))
    XCTAssertEqual(loaded.targets, expected.targets)
  }

  func testUnknownBrowserFamilyRetainsCorruptionRecovery() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appending(path: "PickViaConfig.json")
    let data = Data(
      """
      {
        "schemaVersion": 2,
        "browsers": [
          {
            "id": "com.example.unknown",
            "family": "unknown-browser-family",
            "displayName": "Unknown",
            "bundleIdentifier": "com.example.unknown",
            "isAvailable": true
          }
        ],
        "targets": []
      }
      """.utf8
    )
    try data.write(to: fileURL)

    let outcome = JSONConfigStore(
      directory: directory,
      now: { Date(timeIntervalSince1970: 1_700_000_000) }
    ).loadOutcome()

    XCTAssertEqual(outcome, .recoveredCorruption(.initial))
    XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: directory.appending(path: "PickViaConfig.json.corrupt-1700000000").path
      )
    )
  }

  func testNewChannelApplicationsAndTargetIDsRoundTripUnchanged() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let applications = [validChrome] + newChannelApplications
    let channelTargets = newChannelApplications.enumerated().map { index, application in
      RouteTarget(
        id: BrowserCatalog.targetID(
          bundleIdentifier: application.bundleIdentifier,
          profileIdentifier: nil,
          mode: .normal
        ),
        browserID: application.id,
        label: application.displayName,
        profileIdentifier: nil,
        profileDisplayName: nil,
        mode: .normal,
        isEnabled: true,
        sortOrder: index + 1,
        origin: .detected,
        availability: .available
      )
    }
    let expected = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: applications,
      targets: [validTarget] + channelTargets
    )
    let store = JSONConfigStore(directory: directory)

    try store.save(expected)
    let loaded = try store.load()

    XCTAssertEqual(loaded.browsers.map(\.id), expected.browsers.map(\.id))
    XCTAssertEqual(loaded.browsers.map(\.family), expected.browsers.map(\.family))
    XCTAssertEqual(loaded.browsers.map(\.displayName), expected.browsers.map(\.displayName))
    XCTAssertEqual(loaded.targets.map(\.id), expected.targets.map(\.id))
    XCTAssertEqual(loaded.targets.first?.id, validTarget.id)
  }

  func testCurrentSchemaPreservesDetectedEnabledStates() throws {
    let target = makeTarget(
      id: "default-private",
      profile: nil,
      mode: .private,
      enabled: false
    )
    let validated = try PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [validChrome],
      targets: [target]
    ).validatedAndMigrated()

    XCTAssertFalse(validated.targets[0].isEnabled)
  }

  func testPublishedSchemaTwoPreservesNamedChromiumPrivateChoice() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = JSONConfigStore(directory: directory)
    let named = makeTarget(id: "com.google.Chrome|Profile 1|private",
      profile: "Profile 1", mode: .private, enabled: true)
    let ordinaryPrivate = makeTarget(id: "com.google.Chrome||private",
      profile: nil, mode: .private, enabled: false)
    // v1.0 wrote browsers and flattened targets, before applications/capability.
    let released = Data(#"""
      {"schemaVersion":2,"browsers":[{
        "id":"com.google.Chrome","family":"chromium","displayName":"Google Chrome",
        "bundleIdentifier":"com.google.Chrome","isAvailable":true
      }],"targets":[{
        "id":"com.google.Chrome|Profile 1|private","browserID":"com.google.Chrome",
        "label":"Work Private","profileIdentifier":"Profile 1","profileDisplayName":"Work",
        "profileIdentity":"Profile 1","mode":"private","isEnabled":true,
        "sortOrder":0,"origin":"detected","availability":"available"
      },{
        "id":"com.google.Chrome||private","browserID":"com.google.Chrome",
        "label":"Google Chrome Private","mode":"private","isEnabled":false,
        "sortOrder":1,"origin":"detected","availability":"available"
      }]}
      """#.utf8)
    let source = directory.appending(path: "PickViaConfig.json")
    try released.write(to: source)
    let migrated = try store.load()
    XCTAssertEqual(migrated.targets.map(\.isEnabled), [true, false])
    XCTAssertEqual(migrated.targets.first?.availability, .available)
    XCTAssertEqual(migrated.targets.map(\.id), [named.id, ordinaryPrivate.id])
    XCTAssertEqual(try Data(contentsOf: source), released)
    try store.save(migrated)
    XCTAssertEqual(try store.load().targets.map(\.isEnabled), [true, false])
  }

  func testMissingFileReturnsInitialConfiguration() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = JSONConfigStore(directory: directory)

    XCTAssertEqual(try store.load(), .initial)
  }

  func testSaveThenLoadRoundTripsConfiguration() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = JSONConfigStore(
      directory: directory,
      now: { Date(timeIntervalSince1970: 1_700_000_000) }
    )
    let target = copyTarget(validTarget, label: "工作")
    let expected = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion, applications: [validChrome], targets: [target])

    try store.save(expected)

    let loaded = try store.load()
    XCTAssertEqual(loaded.schemaVersion, expected.schemaVersion)
    XCTAssertEqual(loaded.targets, expected.targets)
    XCTAssertEqual(loaded.browsers.map(\.id), expected.browsers.map(\.id))
    XCTAssertEqual(loaded.browsers.map(\.displayName), expected.browsers.map(\.displayName))
  }

  func testSaveSkipsFirefoxProfileValidationForMailTarget() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let application = RoutedApplication(
      id: "org.mozilla.firefox",
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      capabilities: [
        .browser(family: .firefox, isAvailable: true),
        .mail(isAvailable: true),
      ],
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      browserExecutableURL: URL(
        fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox")
    )
    let mailTarget = RouteTarget(
      id: RouteTarget.mailID(bundleIdentifier: application.bundleIdentifier),
      applicationID: application.id,
      label: "Firefox Mail",
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available,
      capability: .mail
    )
    let expected = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [application],
      targets: [mailTarget]
    )

    let store = JSONConfigStore(directory: directory)
    try store.save(expected)

    XCTAssertEqual(try store.load().targets, [mailTarget])
  }

  func testSavedDocumentDoesNotPersistApplicationOrExecutablePaths() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = JSONConfigStore(directory: directory)

    try store.save(
      PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion, applications: [validChrome],
        targets: [validTarget])
    )

    let data = try Data(contentsOf: directory.appending(path: "PickViaConfig.json"))
    let document = try XCTUnwrap(String(data: data, encoding: .utf8))
    XCTAssertFalse(document.contains("/Applications"))
    XCTAssertFalse(document.contains("applicationURL"))
    XCTAssertFalse(document.contains("executableURL"))
  }

  func testTargetCodableOmitsTransientFirefoxLaunchPathAndDecodeClearsIt() throws {
    let launchPath = "/Users/private-user/Library/Application Support/Firefox/Profiles/work"
    let profileIdentity = FirefoxProfileIdentity.identifier(
      for: URL(fileURLWithPath: launchPath, isDirectory: true)
    )
    let target = RouteTarget(
      id: "org.mozilla.firefox|\(profileIdentity)|normal",
      browserID: "org.mozilla.firefox",
      label: "Work",
      profileIdentifier: "Work",
      profileDisplayName: "Work",
      profileIdentity: profileIdentity,
      profileLaunchPath: launchPath,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )

    let data = try JSONEncoder().encode(target)
    let document = try XCTUnwrap(String(data: data, encoding: .utf8))
    XCTAssertFalse(document.contains(launchPath))
    XCTAssertFalse(document.contains("private-user"))
    XCTAssertFalse(document.contains("profileLaunchPath"))

    let decoded = try JSONDecoder().decode(RouteTarget.self, from: data)
    XCTAssertEqual(decoded.profileIdentity, target.profileIdentity)
    XCTAssertNil(decoded.profileLaunchPath)
  }



  func testValidationPreservesOnlyTheExactProfilePrivateCapabilityAsAvailable() throws {
    let descriptor = BrowserDescriptor(
      bundleIdentifier: "com.example.profile-private-only",
      family: .chromium,
      displayName: "Profile Private Only",
      profileStrategy: .chromium(root: "Synthetic Profile Private Only"),
      launchStrategy: .chromium(
        executableRelativePath: "Contents/MacOS/synthetic",
        profileArgument: "--profile="
      ),
      privateStrategy: .argument("--private"),
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .unsupported,
        browserPrivate: false,
        profile: false,
        profilePrivate: true
      )
    )
    let application = descriptorApplication(descriptor)
    let targets = [
      RouteTarget(
        id: "browser-normal", browserID: application.id, label: "Browser Normal",
        profileIdentifier: nil, profileDisplayName: nil, mode: .normal, isEnabled: true,
        sortOrder: 0, origin: .manual, availability: .available),
      RouteTarget(
        id: "browser-private", browserID: application.id, label: "Browser Private",
        profileIdentifier: nil, profileDisplayName: nil, mode: .private, isEnabled: true,
        sortOrder: 1, origin: .manual, availability: .available),
      RouteTarget(
        id: "profile-normal", browserID: application.id, label: "Profile Normal",
        profileIdentifier: "Profile 1", profileDisplayName: "Work", profileIdentity: "Profile 1",
        mode: .normal, isEnabled: true, sortOrder: 2, origin: .manual,
        availability: .available),
      RouteTarget(
        id: "profile-private", browserID: application.id, label: "Profile Private",
        profileIdentifier: "Profile 1", profileDisplayName: "Work", profileIdentity: "Profile 1",
        mode: .private, isEnabled: true, sortOrder: 3, origin: .manual,
        availability: .available),
    ]

    let validated = try PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [application],
      targets: targets
    ).validatedAndMigrated(descriptors: [descriptor])

    XCTAssertEqual(validated.targets.map(\.id), targets.map(\.id))
    XCTAssertEqual(validated.targets.map(\.isEnabled), [false, false, false, true])
    XCTAssertEqual(
      validated.targets.map(\.availability),
      [.unavailable, .unavailable, .unavailable, .available]
    )

    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = JSONConfigStore(
      directory: directory,
      browserDescriptors: [descriptor]
    )
    try store.save(
      PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion,
        applications: [application],
        targets: targets
      )
    )
    let reloaded = try store.load()
    XCTAssertEqual(reloaded.targets.map(\.isEnabled), [false, false, false, true])
    XCTAssertEqual(
      reloaded.targets.map(\.availability),
      [.unavailable, .unavailable, .unavailable, .available]
    )
  }

  func testSavedFirefoxProfileNamedWorkPersonalPersistsAndReloadsIntact() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let firefox = RoutedApplication(
      id: "org.mozilla.firefox",
      family: .firefox,
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
      isAvailable: true
    )
    let identity = FirefoxProfileIdentity.identifier(
      for: URL(fileURLWithPath: "/Users/private-user/Firefox/Profiles/work-personal")
    )
    let target = RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: firefox.bundleIdentifier,
        profileIdentifier: identity,
        mode: .normal
      ),
      browserID: firefox.id,
      label: "Work/Personal",
      profileIdentifier: "Work/Personal",
      profileDisplayName: "Work/Personal",
      profileIdentity: identity,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let store = JSONConfigStore(directory: directory)
    try store.save(
      PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion,
        applications: [firefox],
        targets: [target]
      )
    )
    let reloaded = try store.load()
    let reloadedTarget = try XCTUnwrap(reloaded.targets.first)
    XCTAssertEqual(reloadedTarget.profileIdentifier, "Work/Personal")
    XCTAssertEqual(reloadedTarget.profileDisplayName, "Work/Personal")
    XCTAssertEqual(reloadedTarget.profileIdentity, identity)
  }

  func testSavedFirefoxConfigurationContainsNoSelectedRootUsernameOrAbsoluteProfilePath() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let selectedRoot = "/Users/private-user/Library/Application Support/Firefox"
    let launchPath = selectedRoot + "/Profiles/work.default-release"
    let profileIdentity = FirefoxProfileIdentity.identifier(
      for: URL(fileURLWithPath: launchPath, isDirectory: true)
    )
    let firefox = RoutedApplication(
      id: "org.mozilla.firefox",
      family: .firefox,
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
      isAvailable: true
    )
    let target = RouteTarget(
      id: "org.mozilla.firefox|\(profileIdentity)|normal",
      browserID: firefox.id,
      label: "Work",
      profileIdentifier: "Work",
      profileDisplayName: "Work",
      profileIdentity: profileIdentity,
      profileLaunchPath: launchPath,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )

    try JSONConfigStore(directory: directory).save(
      PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion, applications: [firefox], targets: [target])
    )

    let data = try Data(contentsOf: directory.appending(path: "PickViaConfig.json"))
    let document = try XCTUnwrap(String(data: data, encoding: .utf8))
    XCTAssertFalse(document.contains("/Users"))
    XCTAssertFalse(document.contains("private-user"))
    XCTAssertFalse(document.contains(selectedRoot))
    XCTAssertFalse(document.contains(launchPath))
  }


  func testCorruptFileIsQuarantinedAndReturnsInitialConfiguration() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appending(path: "PickViaConfig.json")
    try Data("not valid json".utf8).write(to: fileURL)
    let store = JSONConfigStore(
      directory: directory,
      now: { Date(timeIntervalSince1970: 1_700_000_000) }
    )

    XCTAssertEqual(try store.load(), .initial)
    XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath:
          directory
          .appending(path: "PickViaConfig.json.corrupt-1700000000")
          .path
      )
    )
  }

  func testLoadDropsPathBearingOrNoncanonicalDetectedFirefoxTargetIDs() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = "/Users/private-user/Library/Application Support/Firefox/Profiles/legacy"
    let identity = FirefoxProfileIdentity.identifier(
      for: URL(fileURLWithPath: path, isDirectory: true)
    )
    let firefox = RoutedApplication(
      id: "org.mozilla.firefox",
      family: .firefox,
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
      isAvailable: true
    )
    let validTarget = RouteTarget(
      id: "org.mozilla.firefox|\(identity)|normal",
      browserID: firefox.id,
      label: "Valid",
      profileIdentifier: "Valid",
      profileDisplayName: "Valid",
      profileIdentity: identity,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let invalidIDs = [
      "org.mozilla.firefox|\(path)|normal",
      "file:///Users/private-user/legacy-target",
      "org.mozilla.firefox|wrong-opaque-value|normal",
    ]

    for (index, invalidID) in invalidIDs.enumerated() {
      let target = RouteTarget(
        id: invalidID,
        browserID: firefox.id,
        label: "Legacy",
        profileIdentifier: "Legacy",
        profileDisplayName: "Legacy",
        profileIdentity: identity,
        mode: .normal,
        isEnabled: true,
        sortOrder: index + 1,
        origin: .detected,
        availability: .available
      )
      let store = JSONConfigStore(directory: directory.appending(path: "case-\(index)"))
      let config = PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion, applications: [firefox],
        targets: [validTarget, target])
      try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
      try JSONEncoder().encode(config).write(to: store.directory.appending(path: "PickViaConfig.json"))

      let loaded = try store.load()
      XCTAssertEqual(loaded.targets, [validTarget])
    }
  }

  func testStoreAcceptsOpaqueFirefoxIdentityWithManualUUIDTargetID() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = "/Users/private-user/Library/Application Support/Firefox/Profiles/manual"
    let identity = FirefoxProfileIdentity.identifier(
      for: URL(fileURLWithPath: path, isDirectory: true)
    )
    let firefox = RoutedApplication(
      id: "org.mozilla.firefox",
      family: .firefox,
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
      isAvailable: true
    )
    let manual = RouteTarget(
      id: "774bb7ed-d61c-4be7-89f1-6c16daf287be",
      browserID: firefox.id,
      label: "Pinned",
      profileIdentifier: "Work",
      profileDisplayName: "Work",
      profileIdentity: identity,
      profileLaunchPath: path,
      mode: .private,
      isEnabled: true,
      sortOrder: 0,
      origin: .manual,
      availability: .available
    )
    let store = JSONConfigStore(directory: directory)

    try store.save(
      PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion, applications: [firefox], targets: [manual])
    )

    let document = try XCTUnwrap(
      String(
        data: Data(contentsOf: directory.appending(path: "PickViaConfig.json")),
        encoding: .utf8
      )
    )
    XCTAssertTrue(document.contains(manual.id))
    XCTAssertFalse(document.contains(path))
  }


  func testReadFailureIsPropagatedWithoutQuarantiningConfiguration() {
    let fileSystem = ReadFailingFileSystem()
    let store = JSONConfigStore(
      directory: URL(fileURLWithPath: "/virtual/application-support"),
      fileSystem: fileSystem
    )

    XCTAssertThrowsError(try store.load()) { error in
      XCTAssertEqual(error as? ConfigLoadFailure, .readFailed)
    }
    XCTAssertEqual(fileSystem.moveCallCount, 0)
  }

  func testSavingOverExistingFileReplacesConfigurationAndLeavesNoTemporaryFile() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = JSONConfigStore(directory: directory)
    let first = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion, applications: [], targets: [])
    let second = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [validChrome],
      targets: [validTarget]
    )

    try store.save(first)
    try store.save(second)

    let loaded = try store.load()
    XCTAssertEqual(loaded.targets, second.targets)
    XCTAssertEqual(loaded.browsers.map(\.id), second.browsers.map(\.id))
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    XCTAssertFalse(files.contains { $0.hasPrefix("PickViaConfig.json.tmp") })
  }

  func testSaveLeavesNoTemporaryFile() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = JSONConfigStore(directory: directory)

    try store.save(.initial)

    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    XCTAssertFalse(files.contains { $0.hasPrefix("PickViaConfig.json.tmp") })
  }

  func testUpdateReadsLatestConfigurationWrittenByAnotherStoreInstance() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let storeA = JSONConfigStore(directory: directory)
    let storeB = JSONConfigStore(directory: directory)

    try storeA.save(
      PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion,
        applications: [validChrome],
        targets: [validTarget]
      )
    )

    let renamedByB = RouteTarget(
      id: validTarget.id,
      browserID: validTarget.applicationID,
      label: "Updated By Store B",
      profileIdentifier: validTarget.browserOptions?.profileIdentifier,
      profileDisplayName: validTarget.browserOptions?.profileDisplayName,
      profileIdentity: validTarget.browserOptions?.profileIdentity,
      mode: validTarget.mode,
      isEnabled: validTarget.isEnabled,
      sortOrder: validTarget.sortOrder,
      origin: validTarget.origin,
      availability: validTarget.availability
    )
    try storeB.save(
      PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion,
        applications: [validChrome],
        targets: [renamedByB]
      )
    )

    let returned = try storeA.update(fallback: .initial) { persisted in
      XCTAssertEqual(persisted.targets.map(\.label), ["Updated By Store B"])
      var targets = persisted.targets
      targets[0] = RouteTarget(
        id: targets[0].id,
        browserID: targets[0].applicationID,
        label: targets[0].label,
        profileIdentifier: targets[0].browserOptions?.profileIdentifier,
        profileDisplayName: targets[0].browserOptions?.profileDisplayName,
        profileIdentity: targets[0].browserOptions?.profileIdentity,
        mode: targets[0].mode,
        isEnabled: false,
        sortOrder: targets[0].sortOrder,
        origin: targets[0].origin,
        availability: targets[0].availability
      )
      let next = PickViaConfig(
        schemaVersion: persisted.schemaVersion,
        applications: persisted.applications,
        targets: targets
      )
      return (config: next, shouldSave: true, result: next.targets.count)
    }

    XCTAssertEqual(returned, 1)
    let reloaded = try storeB.load()
    XCTAssertEqual(reloaded.targets.map(\.label), ["Updated By Store B"])
    XCTAssertEqual(reloaded.targets.map(\.isEnabled), [false])
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    XCTAssertFalse(files.contains { $0.hasPrefix("PickViaConfig.json.tmp") })
  }

  private func temporaryDirectory() throws -> URL {
    try makeTemporaryDirectory(prefix: "PickViaCoreTests")
  }
}

private let validChrome = RoutedApplication(
  id: "com.google.Chrome",
  family: .chromium,
  displayName: "Google Chrome",
  bundleIdentifier: "com.google.Chrome",
  applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
  executableURL: URL(
    fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
  isAvailable: true
)

private func descriptorApplication(_ descriptor: BrowserDescriptor) -> RoutedApplication {
  RoutedApplication(
    id: descriptor.bundleIdentifier,
    family: descriptor.family,
    displayName: descriptor.displayName,
    bundleIdentifier: descriptor.bundleIdentifier,
    applicationURL: URL(fileURLWithPath: "/Applications/\(descriptor.displayName).app"),
    executableURL: nil,
    isAvailable: true
  )
}

private let newChannelApplications: [RoutedApplication] = [
  channelApplication(
    id: "com.apple.SafariTechnologyPreview",
    family: .safari,
    displayName: "Safari Technology Preview",
    executableName: nil
  ),
  channelApplication(
    id: "com.google.Chrome.dev",
    family: .chromium,
    displayName: "Google Chrome Dev",
    executableName: "Google Chrome Dev"
  ),
  channelApplication(
    id: "com.google.Chrome.canary",
    family: .chromium,
    displayName: "Google Chrome Canary",
    executableName: "Google Chrome Canary"
  ),
  channelApplication(
    id: "com.microsoft.edgemac.Beta",
    family: .chromium,
    displayName: "Microsoft Edge Beta",
    executableName: "Microsoft Edge Beta"
  ),
  channelApplication(
    id: "com.microsoft.edgemac.Dev",
    family: .chromium,
    displayName: "Microsoft Edge Dev",
    executableName: "Microsoft Edge Dev"
  ),
  channelApplication(
    id: "com.microsoft.edgemac.Canary",
    family: .chromium,
    displayName: "Microsoft Edge Canary",
    executableName: "Microsoft Edge Canary"
  ),
  channelApplication(
    id: "com.brave.Browser.beta",
    family: .chromium,
    displayName: "Brave Beta",
    applicationName: "Brave Browser Beta",
    executableName: "Brave Browser Beta"
  ),
  channelApplication(
    id: "com.brave.Browser.nightly",
    family: .chromium,
    displayName: "Brave Nightly",
    applicationName: "Brave Browser Nightly",
    executableName: "Brave Browser Nightly"
  ),
  channelApplication(
    id: "com.vivaldi.Vivaldi.snapshot",
    family: .chromium,
    displayName: "Vivaldi Snapshot",
    executableName: "Vivaldi Snapshot"
  ),
  channelApplication(
    id: "org.mozilla.firefoxdeveloperedition",
    family: .firefox,
    displayName: "Firefox Developer Edition",
    executableName: "firefox"
  ),
  channelApplication(
    id: "org.mozilla.nightly",
    family: .firefox,
    displayName: "Firefox Nightly",
    executableName: "firefox"
  ),
]

private func channelApplication(
  id: String,
  family: BrowserFamily,
  displayName: String,
  applicationName: String? = nil,
  executableName: String?
) -> RoutedApplication {
  let applicationURL = URL(
    fileURLWithPath: "/Applications/\(applicationName ?? displayName).app",
    isDirectory: true
  )
  return RoutedApplication(
    id: id,
    family: family,
    displayName: displayName,
    bundleIdentifier: id,
    applicationURL: applicationURL,
    executableURL: executableName.map {
      applicationURL.appending(path: "Contents/MacOS/\($0)")
    },
    isAvailable: true
  )
}

private let validTarget = RouteTarget(
  id: "com.google.Chrome|Default|normal",
  browserID: validChrome.id,
  label: "Personal",
  profileIdentifier: "Default",
  profileDisplayName: "Personal",
  mode: .normal,
  isEnabled: true,
  sortOrder: 0,
  origin: .detected,
  availability: .available
)

private func makeTarget(
  id: String,
  profile: String?,
  mode: BrowserMode,
  enabled: Bool,
  origin: TargetOrigin = .detected
) -> RouteTarget {
  let baseLabel = profile ?? validChrome.displayName
  return RouteTarget(
    id: id,
    browserID: validChrome.id,
    label: mode == .private ? "\(baseLabel) Private" : baseLabel,
    profileIdentifier: profile,
    profileDisplayName: profile,
    profileIdentity: profile,
    mode: mode,
    isEnabled: enabled,
    sortOrder: 0,
    origin: origin,
    availability: .available
  )
}

private let validSafari = RoutedApplication(
  id: "com.apple.Safari",
  family: .safari,
  displayName: "Safari",
  bundleIdentifier: "com.apple.Safari",
  applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
  executableURL: nil,
  isAvailable: true
)



private func copyTarget(
  _ target: RouteTarget,
  id: String? = nil,
  browserID: String? = nil,
  label: String? = nil,
  profileIdentity: String? = nil
) -> RouteTarget {
  RouteTarget(
    id: id ?? target.id,
    browserID: browserID ?? target.applicationID,
    label: label ?? target.label,
    profileIdentifier: target.profileIdentifier,
    profileDisplayName: target.profileDisplayName,
    profileIdentity: profileIdentity ?? target.profileIdentity,
    mode: target.mode,
    isEnabled: target.isEnabled,
    sortOrder: target.sortOrder,
    origin: target.origin,
    availability: target.availability
  )
}

private enum FileSystemTestError: Error, Equatable {
  case readFailed
}

private final class ReadFailingFileSystem: FileSystem, @unchecked Sendable {
  private let lock = NSLock()
  private var recordedMoveCallCount = 0

  var moveCallCount: Int {
    lock.withLock { recordedMoveCallCount }
  }

  func createDirectory(at url: URL) throws {}

  func fileExists(at url: URL) -> Bool {
    true
  }

  func read(from url: URL) throws -> Data {
    throw FileSystemTestError.readFailed
  }

  func writeAtomically(_ data: Data, to url: URL) throws {
    preconditionFailure("Unexpected write")
  }

  func moveItem(at source: URL, to destination: URL) throws {
    lock.withLock {
      recordedMoveCallCount += 1
    }
  }

  func replaceItem(at destination: URL, with source: URL) throws {
    preconditionFailure("Unexpected replacement")
  }
}
