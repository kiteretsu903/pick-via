import Foundation
import Testing

@testable import PickViaCore

struct ProfileParserTests {
  @Test func firefoxPreservesPhysicalTemporaryPathForLaunchValidation() throws {
    let root = URL(
      fileURLWithPath: "/private/tmp/pickvia-firefox-path-\(UUID().uuidString)",
      isDirectory: true
    )
    let profile = root.appending(path: "PickVia E2E", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let parsed = try FirefoxProfileParser.parse(
      text: """
        [Profile0]
        Name=PickVia E2E
        IsRelative=1
        Path=./PickVia E2E
        [InstallTest]
        Default=./PickVia E2E
        """,
      baseDirectory: root
    )
    let discovered = try #require(parsed.first)
    let directory = try #require(discovered.directoryURL)
    #expect(directory.path == profile.path)
    #expect(discovered.isDefault)
  }

  @Test func chromiumParsesInfoCacheAndSkipsMalformedEntriesInStableOrder() throws {
    let base = URL(fileURLWithPath: "/private/tmp/pickvia-e2e/profiles/chrome", isDirectory: true)
    let profiles = try ChromiumProfileParser.parse(
      data: fixtureData("chromium-local-state.json"),
      baseDirectory: base
    )

    #expect(
      profiles == [
        DiscoveredProfile(
          identifier: "Default",
          displayName: "Personal",
          directoryURL: base.appending(path: "Default", directoryHint: .isDirectory),
          isDefault: true
        ),
        DiscoveredProfile(
          identifier: "Profile 1",
          displayName: "Work",
          directoryURL: base.appending(path: "Profile 1", directoryHint: .isDirectory)
        ),
      ])
  }

  @Test func chromiumRejectsInvalidJSON() {
    #expect(throws: (any Error).self) {
      try ChromiumProfileParser.parse(
        data: Data("not json".utf8),
        baseDirectory: URL(fileURLWithPath: "/private/tmp/pickvia-e2e/profiles/chrome", isDirectory: true)
      )
    }
  }

  @Test(arguments: ["null", "false", "true", "42", "\"text\""])
  func chromiumRejectsScalarJSONRoots(_ fragment: String) {
    #expect(throws: ChromiumProfileParserError.malformedJSON) {
      try ChromiumProfileParser.parse(
        data: Data(fragment.utf8),
        baseDirectory: URL(fileURLWithPath: "/private/tmp/pickvia-e2e/profiles/chrome", isDirectory: true)
      )
    }
  }

  @Test(arguments: [
    #"{"ignored":"\uD800","profile":{"info_cache":{}}}"#,
    #"{"ignored":"\uD800\u0041","profile":{"info_cache":{}}}"#,
    #"{"ignored":"\uDC00","profile":{"info_cache":{}}}"#,
    #"{"\uD800":1,"profile":{"info_cache":{}}}"#,
  ])
  func chromiumRejectsLoneAndInvalidSurrogatesInSkippedStrings(_ fragment: String) {
    #expect(throws: ChromiumProfileParserError.malformedJSON) {
      try ChromiumProfileParser.parse(
        data: Data(fragment.utf8),
        baseDirectory: URL(fileURLWithPath: "/private/tmp/pickvia-e2e/profiles/chrome", isDirectory: true)
      )
    }
  }

  @Test func chromiumAcceptsValidSurrogatePairInSkippedStrings() throws {
    let base = URL(fileURLWithPath: "/private/tmp/pickvia-e2e/profiles/chrome", isDirectory: true)
    let json = #"{"ignored":"\uD83D\uDE00","profile":{"info_cache":{"Default":{"name":"Personal"}}}}"#
    let profiles = try ChromiumProfileParser.parse(
      data: Data(json.utf8),
      baseDirectory: base
    )
    #expect(profiles.map(\.identifier) == ["Default"])
  }

  @Test func chromiumMarksOnlyTheCanonicalDefaultDirectoryAsDefault() throws {
    let profiles = try ChromiumProfileParser.parse(
      data: fixtureData("chromium-local-state.json"),
      baseDirectory: URL(fileURLWithPath: "/private/tmp/pickvia-e2e/profiles/chrome", isDirectory: true)
    )

    #expect(profiles.first { $0.identifier == "Default" }?.isDefault == true)
    #expect(profiles.first { $0.identifier == "Profile 1" }?.isDefault == false)
  }

  @Test func chromiumCustomRootAssignsDirectProfileDirectoryURLs() throws {
    let root = URL(fileURLWithPath: "/private/tmp/pickvia-e2e/profiles/chrome", isDirectory: true)

    let profiles = try ChromiumProfileParser.parse(
      data: fixtureData("chromium-local-state.json"),
      baseDirectory: root
    )

    #expect(
      profiles.map(\.directoryURL) == [
        root.appending(path: "Default", directoryHint: .isDirectory),
        root.appending(path: "Profile 1", directoryHint: .isDirectory),
      ])
  }

  @Test func chromiumCustomRootRejectsNonAbsoluteBaseDirectory() {
    #expect(throws: ChromiumProfileParserError.invalidBaseDirectory) {
      try ChromiumProfileParser.parse(
        data: fixtureData("chromium-local-state.json"),
        baseDirectory: URL(string: "relative/chrome")!
      )
    }
  }

  @Test(
    arguments: ["", ".", "..", "nested/profile", #"nested\profile"#, "/absolute"]
  )
  func chromiumCustomRootRejectsUnsafeProfileIdentifier(_ identifier: String) throws {
    let data = try JSONSerialization.data(withJSONObject: [
      "profile": ["info_cache": [identifier: ["name": "PickVia E2E"]]]
    ])

    let profiles = try ChromiumProfileParser.parse(
      data: data,
      baseDirectory: URL(fileURLWithPath: "/private/tmp/pickvia-profile-root")
    )

    #expect(profiles.isEmpty)
  }

  @Test func firefoxResolvesRelativeAndAbsolutePaths() throws {
    let baseDirectory = URL(fileURLWithPath: "/Users/example/Firefox", isDirectory: true)
    let profiles = try FirefoxProfileParser.parse(
      text: fixtureText("firefox-profiles.ini"),
      baseDirectory: baseDirectory
    )

    #expect(
      profiles == [
        DiscoveredProfile(
          identifier: FirefoxProfileIdentity.identifier(
            for: baseDirectory.appending(
              path: "Profiles/personal.default-release", directoryHint: .isDirectory)
          ),
          displayName: "Personal",
          directoryURL: baseDirectory.appending(
            path: "Profiles/personal.default-release", directoryHint: .isDirectory),
          launchIdentifier: "Personal"
        ),
        DiscoveredProfile(
          identifier: FirefoxProfileIdentity.identifier(
            for: URL(
              fileURLWithPath: "/Users/example/Firefox/Profiles/work", isDirectory: true)
          ),
          displayName: "Work",
          directoryURL: URL(
            fileURLWithPath: "/Users/example/Firefox/Profiles/work", isDirectory: true),
          launchIdentifier: "Work"
        ),
      ])
  }

  @Test func firefoxParsesTheExactDefaultFlagWithoutGuessingFromNames() throws {
    let root = URL(fileURLWithPath: "/Users/example/Firefox", isDirectory: true)
    let profiles = try FirefoxProfileParser.parse(
      text: """
        [Profile0]
        Name=Default-looking Name
        IsRelative=1
        Path=Profiles/ordinary
        [Profile1]
        Name=Work
        IsRelative=1
        Path=Profiles/work
        Default=1
        """,
      baseDirectory: root
    )

    #expect(profiles.first { $0.displayName == "Default-looking Name" }?.isDefault == false)
    #expect(profiles.first { $0.displayName == "Work" }?.isDefault == true)
  }

  @Test func firefoxInstallDefaultOverridesLegacyGlobalDefault() throws {
    let root = URL(fileURLWithPath: "/Users/example/Firefox", isDirectory: true)
    let profiles = try FirefoxProfileParser.parse(
      text: """
        [Profile0]
        Name=Compatibility
        IsRelative=1
        Path=Profiles/compatibility
        Default=1
        [Profile1]
        Name=Release
        IsRelative=1
        Path=Profiles/release
        [Install308046B0AF4A39CB]
        Default=Profiles/release
        Locked=1
        """,
      baseDirectory: root
    )

    #expect(profiles.first { $0.displayName == "Compatibility" }?.isDefault == false)
    #expect(profiles.first { $0.displayName == "Release" }?.isDefault == true)
  }

  @Test func firefoxDistinctInstallDefaultsAreNotAbsorbedWithoutInstallDisambiguation() throws {
    let root = URL(fileURLWithPath: "/Users/example/Firefox", isDirectory: true)
    let profiles = try FirefoxProfileParser.parse(
      text: """
        [Profile0]
        Name=Release
        IsRelative=1
        Path=Profiles/release
        [Profile1]
        Name=Beta
        IsRelative=1
        Path=Profiles/beta
        [InstallRelease]
        Default=Profiles/release
        [InstallBeta]
        Default=Profiles/beta
        """,
      baseDirectory: root
    )

    #expect(profiles.allSatisfy { !$0.isDefault })
  }

  @Test func firefoxIgnoresNonProfileSectionsAndAcceptsExactRelativeFlags() throws {
    let text = """
      [Profile0]
      Name=Valid
      IsRelative=1
      Path=Profiles/../Profiles/valid
      [ProfileWork]
      Name=Wrong Section
      IsRelative=1
      Path=Profiles/wrong
      [Profile2]
      Name=Absolute
      IsRelative=0
      Path=/Users/example/Firefox/Profiles/absolute
      """

    let profiles = try FirefoxProfileParser.parse(
      text: text,
      baseDirectory: URL(fileURLWithPath: "/Users/example/Firefox", isDirectory: true)
    )

    #expect(profiles.map(\.displayName) == ["Absolute", "Valid"])
    #expect(profiles.map(\.identifier).allSatisfy { $0.hasPrefix("firefox-profile-v1:") })
    #expect(
      profiles.compactMap(\.directoryURL?.path) == [
        "/Users/example/Firefox/Profiles/absolute",
        "/Users/example/Firefox/Profiles/valid",
      ])
  }

  @Test(
    arguments: [
      """
      [Profile0]
      IsRelative=1
      Path=Profiles/missing-name
      """,
      """
      [Profile0]
      Name=Missing Path
      IsRelative=1
      """,
      """
      [Profile0]
      Name=Missing Relative Flag
      Path=Profiles/missing-flag
      """,
      """
      [Profile0]
      Name=Invalid Relative Flag
      IsRelative=true
      Path=Profiles/invalid-flag
      """,
      """
      [Profile0]
      Name=Invalid Absolute Path
      IsRelative=0
      Path=Profiles/not-absolute
      """,
    ]
  )
  func firefoxRejectsEveryStructurallyMalformedNumericProfileSection(_ text: String) {
    do {
      _ = try FirefoxProfileParser.parse(
        text: text,
        baseDirectory: URL(fileURLWithPath: "/Users/private-user/Firefox", isDirectory: true)
      )
      Issue.record("Expected a sanitized malformed-profile parser error")
    } catch {
      #expect(error as? FirefoxProfileParserError == .malformedProfileSection)
      let description = String(describing: error)
      #expect(!description.contains("private-user"))
      #expect(!description.contains("Profiles/"))
    }
  }

  @Test func firefoxLegitimatelyEmptyProfilesDocumentIsValid() throws {
    let profiles = try FirefoxProfileParser.parse(
      text: """
        [General]
        StartWithLastProfile=1

        [Install308046B0AF4A39CB]
        Default=Profiles/default-release
        Locked=1
        """,
      baseDirectory: URL(fileURLWithPath: "/Users/example/Firefox", isDirectory: true)
    )

    #expect(profiles.isEmpty)
  }

  @Test func firefoxIdentifiersAreOpaqueDeterministicAndIndependentOfMutableName() throws {
    let root = URL(
      fileURLWithPath: "/Users/private-user/Library/Application Support/Firefox",
      isDirectory: true
    )
    let original = try FirefoxProfileParser.parse(
      text: """
        [Profile0]
        Name=Original Name
        IsRelative=1
        Path=Profiles/work.default-release
        """,
      baseDirectory: root
    )
    let renamed = try FirefoxProfileParser.parse(
      text: """
        [Profile0]
        Name=Renamed Profile
        IsRelative=1
        Path=Profiles/work.default-release
        """,
      baseDirectory: root
    )

    let originalProfile = try #require(original.first)
    let renamedProfile = try #require(renamed.first)
    #expect(originalProfile.identifier == renamedProfile.identifier)
    #expect(originalProfile.identifier.hasPrefix("firefox-profile-v1:"))
    #expect(!originalProfile.identifier.contains("/Users"))
    #expect(!originalProfile.identifier.contains("private-user"))
    #expect(!originalProfile.identifier.contains(root.path))
    #expect(!originalProfile.identifier.contains("work.default-release"))
    #expect(
      originalProfile.directoryURL?.path
        == "/Users/private-user/Library/Application Support/Firefox/Profiles/work.default-release"
    )
  }

  @Test func firefoxDuplicateNamesRemainDistinctWithoutLeakingEitherPath() throws {
    let root = URL(fileURLWithPath: "/Users/private-user/Firefox", isDirectory: true)
    let profiles = try FirefoxProfileParser.parse(
      text: """
        [Profile0]
        Name=Same Name
        IsRelative=1
        Path=Profiles/one
        [Profile1]
        Name=Same Name
        IsRelative=1
        Path=Profiles/two
        """,
      baseDirectory: root
    )

    #expect(profiles.count == 2)
    #expect(Set(profiles.map(\.identifier)).count == 2)
    #expect(profiles.allSatisfy { $0.identifier.hasPrefix("firefox-profile-v1:") })
    #expect(profiles.allSatisfy { !$0.identifier.contains(root.path) })
  }

  @Test func firefoxOpaqueIdentityValidationAcceptsOnlyLowercaseSHA256Hex() {
    let valid = FirefoxProfileIdentity.identifier(
      for: URL(fileURLWithPath: "/profiles/work", isDirectory: true)
    )

    #expect(FirefoxProfileIdentity.isOpaqueIdentifier(valid))
    #expect(
      !FirefoxProfileIdentity.isOpaqueIdentifier(
        FirefoxProfileIdentity.prefix + String(repeating: "٠", count: 64)
      ))
    #expect(
      !FirefoxProfileIdentity.isOpaqueIdentifier(
        FirefoxProfileIdentity.prefix + String(repeating: "A", count: 64)
      ))
  }
}

func fixtureData(_ name: String) throws -> Data {
  try Data(contentsOf: fixtureURL(name))
}

func fixtureText(_ name: String) throws -> String {
  try String(contentsOf: fixtureURL(name), encoding: .utf8)
}

func fixtureURL(_ name: String) -> URL {
  URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appending(path: "Fixtures")
    .appending(path: name)
}
