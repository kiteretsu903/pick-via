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
    let directory = try makeTemporaryDirectory()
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
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = JSONConfigStore(directory: directory, now: { Date(timeIntervalSince1970: 1_700_000_000) })
    XCTAssertEqual(store.loadOutcome(), .missing(.initial))
    XCTAssertEqual(try store.load(), .initial)

    try store.save(.initial)
    XCTAssertEqual(store.loadOutcome(), .loaded(.initial))

    let fileURL = directory.appending(path: "PickViaConfig.json")
    let original = Data("not json".utf8)
    try original.write(to: fileURL)
    XCTAssertEqual(store.loadOutcome(), .recoveredCorruption(.initial))
    XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    let backup = directory.appending(path: "PickViaConfig.json.corrupt-1700000000")
    XCTAssertEqual(try Data(contentsOf: backup), original)
  }

  func testFutureSchemaIsQuarantinedAndSemanticErrorsSanitizePerEntry() throws {
    let futureSchemaDirectory = try makeTemporaryDirectory()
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
    let directory = try makeTemporaryDirectory()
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
    let directory = try makeTemporaryDirectory()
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

  func testSupportedBrowserTargetsRoundTrip() throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let applications = BrowserDescriptor.supported.map(descriptorApplication)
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
    XCTAssertEqual(loaded.browsers.map(\.family), expected.browsers.map(\.family))
    XCTAssertEqual(loaded.browsers.map(\.displayName), expected.browsers.map(\.displayName))
    XCTAssertEqual(loaded.targets, expected.targets)
  }

  func testUnknownBrowserFamilyRetainsCorruptionRecovery() throws {
    let directory = try makeTemporaryDirectory()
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

  func testPublishedSchemaTwoPreservesNamedChromiumPrivateChoice() throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = JSONConfigStore(directory: directory)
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
    XCTAssertEqual(migrated.targets.map(\.id), ["com.google.Chrome|Profile 1|private", "com.google.Chrome||private"])
    XCTAssertEqual(try Data(contentsOf: source), released)
    try store.save(migrated)
    XCTAssertEqual(try store.load().targets.map(\.isEnabled), [true, false])
  }

  func testSaveSkipsFirefoxProfileValidationForMailTarget() throws {
    let directory = try makeTemporaryDirectory()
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

    let directory = try makeTemporaryDirectory()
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
    XCTAssertEqual(reloaded.targets.map(\.id), targets.map(\.id))
    XCTAssertEqual(reloaded.targets.map(\.isEnabled), [false, false, false, true])
    XCTAssertEqual(
      reloaded.targets.map(\.availability),
      [.unavailable, .unavailable, .unavailable, .available]
    )
  }

  func testFirefoxRoundTripKeepsNameAndIdentityButOmitsLocalPaths() throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let launchPath = "/Users/private-user/Library/Application Support/Firefox/Profiles/work.default-release"
    let profileIdentity = FirefoxProfileIdentity.identifier(
      for: URL(fileURLWithPath: launchPath, isDirectory: true)
    )
    let target = RouteTarget(
      id: "org.mozilla.firefox|\(profileIdentity)|normal",
      browserID: firefox.id,
      label: "Work/Personal",
      profileIdentifier: "Work/Personal",
      profileDisplayName: "Work/Personal",
      profileIdentity: profileIdentity,
      profileLaunchPath: launchPath,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )

    let manual = RouteTarget(
      id: "774bb7ed-d61c-4be7-89f1-6c16daf287be",
      browserID: firefox.id,
      label: "Pinned",
      profileIdentifier: "Work",
      profileDisplayName: "Work",
      profileIdentity: profileIdentity,
      profileLaunchPath: launchPath,
      mode: .private,
      isEnabled: true,
      sortOrder: 1,
      origin: .manual,
      availability: .available
    )
    let store = JSONConfigStore(directory: directory)
    try store.save(
      PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion, applications: [firefox], targets: [target, manual])
    )

    let data = try Data(contentsOf: directory.appending(path: "PickViaConfig.json"))
    let document = try XCTUnwrap(String(data: data, encoding: .utf8))
    XCTAssertFalse(document.contains("/Applications"))
    XCTAssertFalse(document.contains("applicationURL"))
    XCTAssertFalse(document.contains("browserExecutableURL"))
    XCTAssertFalse(document.contains("executableURL"))
    XCTAssertFalse(document.contains("profileLaunchPath"))
    XCTAssertFalse(document.contains("private-user"))

    let loaded = try store.load()
    XCTAssertEqual(loaded.targets.map(\.id), [target.id, manual.id])
    let reloaded = try XCTUnwrap(loaded.targets.first)
    XCTAssertEqual(reloaded.profileIdentifier, "Work/Personal")
    XCTAssertEqual(reloaded.profileDisplayName, "Work/Personal")
    XCTAssertEqual(reloaded.profileIdentity, profileIdentity)
    XCTAssertNil(reloaded.profileLaunchPath)
  }

  func testLoadDropsPathBearingOrNoncanonicalDetectedFirefoxTargetIDs() throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = "/Users/private-user/Library/Application Support/Firefox/Profiles/legacy"
    let identity = FirefoxProfileIdentity.identifier(
      for: URL(fileURLWithPath: path, isDirectory: true)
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

    let invalidTargets = invalidIDs.enumerated().map { index, invalidID in
      RouteTarget(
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
    }
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion, applications: [firefox],
      targets: [validTarget] + invalidTargets)
    try JSONEncoder().encode(config).write(to: directory.appending(path: "PickViaConfig.json"))

    let loaded = try JSONConfigStore(directory: directory).load()
    XCTAssertEqual(loaded.targets, [validTarget])
  }

  func testReadFailureIsPropagatedWithoutQuarantiningConfiguration() throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appending(path: "PickViaConfig.json")
    try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: false)
    let store = JSONConfigStore(directory: directory)
    XCTAssertEqual(store.loadOutcome(), .failure(.readFailed))
    XCTAssertThrowsError(try store.load()) { error in
      XCTAssertEqual(error as? ConfigLoadFailure, .readFailed)
    }
    XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
  }

  func testSavingOverExistingFileReplacesConfigurationAndLeavesNoTemporaryFile() throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = JSONConfigStore(directory: directory)
    let second = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [validChrome],
      targets: [copyTarget(validTarget, label: "工作")]
    )

    try store.save(.initial)
    try store.save(second)

    let loaded = try store.load()
    XCTAssertEqual(loaded.targets, second.targets)
    XCTAssertEqual(loaded.browsers.map(\.id), second.browsers.map(\.id))
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    XCTAssertFalse(files.contains { $0.hasPrefix("PickViaConfig.json.tmp") })
  }

  func testUpdateReadsLatestConfigurationWrittenByAnotherStoreInstance() throws {
    let directory = try makeTemporaryDirectory()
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

    let renamedByB = copyTarget(validTarget, label: "Updated By Store B")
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
  }
}

private let firefox = RoutedApplication(
  id: "org.mozilla.firefox",
  family: .firefox,
  displayName: "Firefox",
  bundleIdentifier: "org.mozilla.firefox",
  applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
  executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
  isAvailable: true
)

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
