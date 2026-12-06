import Foundation
import Testing

@testable import PickViaCore

@Suite("DuckDuckGo managed state store")
struct DuckDuckGoManagedStateStoreTests {
  private let fixedIdentifier = UUID(
    uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
  )!

  @Test func prepareHomeWritesOnlyIsolatedFirePreferences() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DuckDuckGoManagedStateStore(rootDirectory: root)

    let session = try store.prepareHome(identifier: fixedIdentifier)

    let appStore = session.homeDirectory.appending(
      path:
        "Library/Containers/com.duckduckgo.macos.browser/Data/Library/Application Support/AppKeyValueStore"
    )
    let defaults = session.homeDirectory.appending(
      path: "Library/Preferences/com.duckduckgo.macos.browser.plist"
    )
    let appValues = try #require(
      PropertyListSerialization.propertyList(
        from: Data(contentsOf: appStore),
        format: nil
      ) as? [String: Any]
    )
    let defaultValues = try #require(
      PropertyListSerialization.propertyList(
        from: Data(contentsOf: defaults),
        format: nil
      ) as? [String: Any]
    )

    #expect(session.identifier == fixedIdentifier)
    #expect(session.sessionDirectory == root.appending(path: fixedIdentifier.uuidString))
    #expect(session.homeDirectory == session.sessionDirectory.appending(path: "Home"))
    #expect(session.sessionURL == session.sessionDirectory.appending(path: "Session.json"))
    #expect(appValues["startup-window-type"] as? String == "fire-window")
    #expect(defaultValues["contextual.onboarding.state"] as? String == "completed")
    #expect(defaultValues["onboarding.finished"] as? Bool == true)
    #expect(defaultValues["preferences.startup.restore-previous-session"] as? Bool == false)
    #expect(!appStore.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path))
  }

  @Test func prepareHomeSecuresCreatedDirectoriesAndFiles() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DuckDuckGoManagedStateStore(rootDirectory: root)

    let session = try store.prepareHome(identifier: fixedIdentifier)
    let enumerator = try #require(
      FileManager.default.enumerator(
        at: root,
        includingPropertiesForKeys: [.isDirectoryKey]
      )
    )
    #expect(try permissions(of: root) == 0o700)
    for case let url as URL in enumerator {
      let isDirectory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
      #expect(try permissions(of: url) == (isDirectory ? 0o700 : 0o600))
    }
    #expect(!FileManager.default.fileExists(atPath: session.sessionURL.path))
  }

  @Test func prepareHomeRejectsExistingSessionWithoutChangingIt() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let sessionDirectory = root.appending(path: fixedIdentifier.uuidString)
    try FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
    let sentinel = sessionDirectory.appending(path: "keep")
    try Data("keep".utf8).write(to: sentinel)
    let store = DuckDuckGoManagedStateStore(rootDirectory: root)

    #expect(throws: DuckDuckGoManagedStateStoreError.sessionAlreadyExists) {
      try store.prepareHome(identifier: fixedIdentifier)
    }
    #expect(try Data(contentsOf: sentinel) == Data("keep".utf8))
  }

  @Test func sessionRecordRoundTripsPendingAndManagedAcrossRestart() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DuckDuckGoManagedStateStore(rootDirectory: root)
    let session = try store.prepareHome(identifier: fixedIdentifier)

    let pending = DuckDuckGoSessionRecord(
      identifier: session.identifier,
      processIdentifier: nil,
      launchDate: nil,
      applicationPath: "/Applications/DuckDuckGo.app",
      executablePath: "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo"
    )
    try store.save(pending, for: session)
    #expect(try permissions(of: session.sessionURL) == 0o600)
    let reopened = DuckDuckGoManagedStateStore(rootDirectory: root)
    #expect(try reopened.sessions() == [.valid(.init(session: session, record: pending))])

    let managed = DuckDuckGoSessionRecord(
      identifier: session.identifier,
      processIdentifier: 4_321,
      launchDate: Date(timeIntervalSince1970: 1_234),
      applicationPath: "/Applications/DuckDuckGo.app",
      executablePath: "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo"
    )
    try store.save(managed, for: session)
    #expect(try reopened.sessions() == [.valid(.init(session: session, record: managed))])
    #expect(!FileManager.default.fileExists(atPath: session.legacyMarkerURL.path))
    #expect(!FileManager.default.fileExists(atPath: session.legacyQuarantineURL.path))
    _ = try Data(contentsOf: session.sessionURL)
  }

  @Test func sessionsReadPublishedLegacyV151AndV13Formats() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DuckDuckGoManagedStateStore(rootDirectory: root)

    let v15ManagedID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    let v15ManagedSession = try store.prepareHome(identifier: v15ManagedID)
    let date = Date(timeIntervalSince1970: 2_000)
    try store.writeLegacyJournalV1Managed(
      identifier: v15ManagedID,
      processIdentifier: 1_001,
      launchDate: date,
      for: v15ManagedSession
    )

    let v15PendingID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    let v15PendingSession = try store.prepareHome(identifier: v15PendingID)
    try store.writeLegacyJournalV1Pending(
      identifier: v15PendingID,
      processIdentifier: 1_002,
      launchDate: nil,
      for: v15PendingSession
    )

    let v13ProcessID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    let v13ProcessSession = try store.prepareHome(identifier: v13ProcessID)
    try store.writeLegacyProcess(
      identifier: v13ProcessID,
      processIdentifier: 1_003,
      launchDate: date,
      for: v13ProcessSession
    )

    let loaded = try store.sessions()
    #expect(loaded.count == 3)
    #expect(
      loaded == [
        .valid(
          .init(
            session: v15ManagedSession,
            record: DuckDuckGoSessionRecord(
              schemaVersion: 1,
              identifier: v15ManagedID,
              processIdentifier: 1_001,
              launchDate: date,
              applicationPath: "/Applications/DuckDuckGo.app",
              executablePath: "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo"
            )
          )
        ),
        .valid(
          .init(
            session: v15PendingSession,
            record: DuckDuckGoSessionRecord(
              schemaVersion: 1,
              identifier: v15PendingID,
              processIdentifier: 1_002,
              launchDate: nil,
              applicationPath: "/Applications/DuckDuckGo.app",
              executablePath: "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo"
            )
          )
        ),
        .valid(
          .init(
            session: v13ProcessSession,
            record: DuckDuckGoSessionRecord(
              schemaVersion: 1,
              identifier: v13ProcessID,
              processIdentifier: 1_003,
              launchDate: date,
              applicationPath: "/Applications/DuckDuckGo.app",
              executablePath: "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo"
            )
          )
        ),
      ]
    )
  }

  @Test func corruptWrongSchemaOrSymlinkSessionFilesLoadAsInvalid() throws {
    let root = temporaryRoot()
    let external = temporaryRoot()
    defer {
      try? FileManager.default.removeItem(at: root)
      try? FileManager.default.removeItem(at: external)
    }
    let store = DuckDuckGoManagedStateStore(rootDirectory: root)
    let corruptSession = try store.prepareHome(identifier: UUID())
    try Data("not-json".utf8).write(to: corruptSession.sessionURL)

    let wrongSchemaSession = try store.prepareHome(identifier: UUID())
    let wrongSchema = DuckDuckGoSessionRecord(
      schemaVersion: 99,
      identifier: wrongSchemaSession.identifier,
      processIdentifier: 4_321,
      launchDate: Date(timeIntervalSince1970: 1_234),
      applicationPath: "/Applications/DuckDuckGo.app",
      executablePath: "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo"
    )
    try JSONEncoder().encode(wrongSchema).write(to: wrongSchemaSession.sessionURL)

    let symlinkSession = try store.prepareHome(identifier: UUID())
    try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
    let externalFile = external.appending(path: "Session.json")
    try Data("{}".utf8).write(to: externalFile)
    try FileManager.default.createSymbolicLink(at: symlinkSession.sessionURL, withDestinationURL: externalFile)

    let emptySession = try store.prepareHome(identifier: UUID())

    let loaded = try store.sessions()
    let expectedInvalid = Set([
      corruptSession.identifier,
      wrongSchemaSession.identifier,
      symlinkSession.identifier,
      emptySession.identifier,
    ])
    #expect(Set(loaded.map { $0.session.identifier }) == expectedInvalid)
    for entry in loaded {
      guard case .invalid = entry else {
        Issue.record("Expected invalid session for \(entry.session.identifier)")
        continue
      }
    }
  }

  @Test func saveRejectsForeignMismatchAndSymlinkedPaths() throws {
    let root = temporaryRoot()
    let foreignRoot = temporaryRoot()
    defer {
      try? FileManager.default.removeItem(at: root)
      try? FileManager.default.removeItem(at: foreignRoot)
    }
    let store = DuckDuckGoManagedStateStore(rootDirectory: root)
    let foreignStore = DuckDuckGoManagedStateStore(rootDirectory: foreignRoot)
    let foreignSession = try foreignStore.prepareHome(identifier: fixedIdentifier)
    let localSession = try store.prepareHome(identifier: fixedIdentifier)

    #expect(throws: DuckDuckGoManagedStateStoreError.invalidSession) {
      try store.save(record(identifier: fixedIdentifier), for: foreignSession)
    }
    #expect(throws: DuckDuckGoManagedStateStoreError.markerIdentifierMismatch) {
      try store.save(record(identifier: UUID()), for: localSession)
    }

    let symlinkRoot = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: symlinkRoot) }
    try FileManager.default.createSymbolicLink(at: symlinkRoot, withDestinationURL: root)
    let linkedStore = DuckDuckGoManagedStateStore(rootDirectory: symlinkRoot)
    #expect(throws: DuckDuckGoManagedStateStoreError.invalidSession) {
      try linkedStore.save(record(identifier: fixedIdentifier), for: localSession)
    }
  }

  @Test func removeSessionDeletesOnlyOwnedDirectoryAndRefusesSymlinks() throws {
    let root = temporaryRoot()
    let target = temporaryRoot()
    defer {
      try? FileManager.default.removeItem(at: root)
      try? FileManager.default.removeItem(at: target)
    }
    let store = DuckDuckGoManagedStateStore(rootDirectory: root)
    let session = try store.prepareHome(identifier: fixedIdentifier)
    try store.save(record(identifier: fixedIdentifier), for: session)
    try store.removeSession(identifier: fixedIdentifier)
    #expect(!FileManager.default.fileExists(atPath: session.sessionDirectory.path))

    // Never follow or remove a symlinked UUID child.
    let linkID = UUID()
    let targetFile = target.appending(path: "keep.txt")
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    try Data("keep".utf8).write(to: targetFile)
    try FileManager.default.createSymbolicLink(
      at: root.appending(path: linkID.uuidString),
      withDestinationURL: target
    )
    #expect(throws: DuckDuckGoManagedStateStoreError.invalidSession) {
      try store.removeSession(identifier: linkID)
    }
    #expect(FileManager.default.fileExists(atPath: targetFile.path))
  }

  private func temporaryRoot() -> URL {
    makeTemporaryDirectoryURL(prefix: "PickViaManagedStateTests")
  }

  private func record(identifier: UUID) -> DuckDuckGoSessionRecord {
    DuckDuckGoSessionRecord(
      identifier: identifier,
      processIdentifier: 4_321,
      launchDate: Date(timeIntervalSince1970: 1_234),
      applicationPath: "/Applications/DuckDuckGo.app",
      executablePath: "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo"
    )
  }

  private func permissions(of url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return try #require(attributes[.posixPermissions] as? Int) & 0o777
  }
}
