import Foundation

public struct DuckDuckGoManagedSession: Equatable, Sendable {
  public let identifier: UUID
  public let sessionDirectory: URL
  public let homeDirectory: URL
  public var sessionURL: URL { sessionDirectory.appending(path: "Session.json") }
  var legacyMarkerURL: URL { sessionDirectory.appending(path: "Process.json") }
  var legacyQuarantineURL: URL { sessionDirectory.appending(path: "Quarantine.json") }

  public init(
    identifier: UUID,
    sessionDirectory: URL,
    homeDirectory: URL
  ) {
    self.identifier = identifier
    self.sessionDirectory = sessionDirectory
    self.homeDirectory = homeDirectory
  }
}

public struct DuckDuckGoSessionRecord: Codable, Equatable, Sendable {
  public static let currentSchemaVersion = 2

  public let schemaVersion: Int
  public let identifier: UUID
  public let processIdentifier: Int32?
  public let launchDate: Date?
  public let applicationPath: String
  public let executablePath: String

  public init(
    schemaVersion: Int = Self.currentSchemaVersion,
    identifier: UUID,
    processIdentifier: Int32?,
    launchDate: Date?,
    applicationPath: String,
    executablePath: String
  ) {
    self.schemaVersion = schemaVersion
    self.identifier = identifier
    self.processIdentifier = processIdentifier
    self.launchDate = launchDate
    self.applicationPath = applicationPath
    self.executablePath = executablePath
  }
}

public struct DuckDuckGoManagedSessionRecord: Equatable, Sendable {
  public let session: DuckDuckGoManagedSession
  public let record: DuckDuckGoSessionRecord

  public init(
    session: DuckDuckGoManagedSession,
    record: DuckDuckGoSessionRecord
  ) {
    self.session = session
    self.record = record
  }
}

public enum DuckDuckGoLoadedSession: Equatable, Sendable {
  case valid(DuckDuckGoManagedSessionRecord)
  case invalid(session: DuckDuckGoManagedSession)

  public var session: DuckDuckGoManagedSession {
    switch self {
    case .valid(let record): record.session
    case .invalid(let session): session
    }
  }
}

public protocol DuckDuckGoManagedStateStoring: Sendable {
  func prepareHome(identifier: UUID) throws -> DuckDuckGoManagedSession
  func save(_ record: DuckDuckGoSessionRecord, for session: DuckDuckGoManagedSession) throws
  func sessions() throws -> [DuckDuckGoLoadedSession]
  func removeSession(identifier: UUID) throws
}

public enum DuckDuckGoManagedStateStoreError: Error, Equatable, Sendable {
  case sessionAlreadyExists
  case invalidSession
  case markerIdentifierMismatch
}

public struct DuckDuckGoManagedStateStore: DuckDuckGoManagedStateStoring, Sendable {
  public static var defaultRootDirectory: URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appending(path: "PickVia/DuckDuckGoFire", directoryHint: .isDirectory)
  }

  public let rootDirectory: URL

  public init(rootDirectory: URL = Self.defaultRootDirectory) {
    self.rootDirectory = rootDirectory.standardizedFileURL
  }

  public func prepareHome(identifier: UUID = UUID()) throws -> DuckDuckGoManagedSession {
    let fileManager = FileManager.default
    try createRootIfNeeded(fileManager: fileManager)
    let session = derivedSession(identifier: identifier)
    guard try !entryExists(at: session.sessionDirectory, fileManager: fileManager) else {
      throw DuckDuckGoManagedStateStoreError.sessionAlreadyExists
    }

    var createdSessionRoot = false
    do {
      try fileManager.createDirectory(
        at: session.sessionDirectory,
        withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700]
      )
      createdSessionRoot = true
      let appStoreDirectory = try createSessionDirectories(
        session: session,
        fileManager: fileManager
      )
      let appStore = appStoreDirectory.appending(path: "AppKeyValueStore")
      let defaults = session.homeDirectory.appending(
        path: "Library/Preferences/com.duckduckgo.macos.browser.plist"
      )
      try writePropertyList(
        ["startup-window-type": "fire-window"],
        to: appStore,
        fileManager: fileManager
      )
      try writePropertyList(
        [
          "contextual.onboarding.state": "completed",
          "onboarding.finished": true,
          "preferences.startup.restore-previous-session": false,
        ],
        to: defaults,
        fileManager: fileManager
      )
      return session
    } catch {
      if createdSessionRoot {
        try? fileManager.removeItem(at: session.sessionDirectory)
      }
      throw error
    }
  }

  public func save(_ record: DuckDuckGoSessionRecord, for session: DuckDuckGoManagedSession) throws {
    let fileManager = FileManager.default
    try validateSession(session, fileManager: fileManager)
    guard record.identifier == session.identifier else {
      throw DuckDuckGoManagedStateStoreError.markerIdentifierMismatch
    }
    guard record.schemaVersion == DuckDuckGoSessionRecord.currentSchemaVersion,
      record.processIdentifier.map({ $0 > 0 }) ?? true
    else {
      throw DuckDuckGoManagedStateStoreError.invalidSession
    }
    if try entryExists(at: session.sessionURL, fileManager: fileManager),
      !isRegularFileAndNotSymbolicLink(session.sessionURL, fileManager: fileManager)
    {
      throw DuckDuckGoManagedStateStoreError.invalidSession
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(record).write(to: session.sessionURL, options: [.atomic])
    try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: session.sessionURL.path)
  }

  public func sessions() throws -> [DuckDuckGoLoadedSession] {
    let fileManager = FileManager.default
    guard try entryExists(at: rootDirectory, fileManager: fileManager) else {
      return []
    }
    guard isDirectoryAndNotSymbolicLink(rootDirectory, fileManager: fileManager) else {
      throw DuckDuckGoManagedStateStoreError.invalidSession
    }

    let children = try fileManager.contentsOfDirectory(
      at: rootDirectory,
      includingPropertiesForKeys: nil
    )
    var result: [DuckDuckGoLoadedSession] = []
    for child in children where !child.lastPathComponent.hasPrefix(".") {
      guard
        let identifier = UUID(uuidString: child.lastPathComponent),
        child.lastPathComponent == identifier.uuidString,
        isDirectoryAndNotSymbolicLink(child, fileManager: fileManager)
      else { continue }

      let session = derivedSession(identifier: identifier)
      result.append(loadSession(session, fileManager: fileManager))
    }
    return result.sorted {
      $0.session.identifier.uuidString < $1.session.identifier.uuidString
    }
  }

  public func removeSession(identifier: UUID) throws {
    let fileManager = FileManager.default
    guard try entryExists(at: rootDirectory, fileManager: fileManager) else { return }
    guard isDirectoryAndNotSymbolicLink(rootDirectory, fileManager: fileManager) else {
      throw DuckDuckGoManagedStateStoreError.invalidSession
    }
    let sessionDirectory = rootDirectory.appending(path: identifier.uuidString)
    guard try entryExists(at: sessionDirectory, fileManager: fileManager) else { return }
    guard isDirectoryAndNotSymbolicLink(sessionDirectory, fileManager: fileManager) else {
      throw DuckDuckGoManagedStateStoreError.invalidSession
    }
    try fileManager.removeItem(at: sessionDirectory)
  }

  private func loadSession(
    _ session: DuckDuckGoManagedSession,
    fileManager: FileManager
  ) -> DuckDuckGoLoadedSession {
    if (try? entryExists(at: session.sessionURL, fileManager: fileManager)) == true {
      guard isRegularFileAndNotSymbolicLink(session.sessionURL, fileManager: fileManager),
        let data = try? Data(contentsOf: session.sessionURL),
        let record = decodeSessionFile(data: data, expectedIdentifier: session.identifier)
      else {
        return .invalid(session: session)
      }
      return .valid(DuckDuckGoManagedSessionRecord(session: session, record: record))
    }

    // Legacy upgrade support for published v1.3/v1.4 Process.json and Quarantine.json.
    return loadLegacyFiles(for: session, fileManager: fileManager)
  }

  private func decodeSessionFile(
    data: Data,
    expectedIdentifier: UUID
  ) -> DuckDuckGoSessionRecord? {
    let decoder = JSONDecoder()
    if let record = try? decoder.decode(DuckDuckGoSessionRecord.self, from: data),
      record.schemaVersion == DuckDuckGoSessionRecord.currentSchemaVersion,
      record.identifier == expectedIdentifier,
      record.processIdentifier.map({ $0 > 0 }) ?? true
    {
      return record
    }
    if let legacy = try? decoder.decode(LegacySessionJournalV1.self, from: data),
      legacy.identifier == expectedIdentifier
    {
      return legacy.asSessionRecord()
    }
    return nil
  }

  private func loadLegacyFiles(
    for session: DuckDuckGoManagedSession,
    fileManager: FileManager
  ) -> DuckDuckGoLoadedSession {
    let hasProcess = (try? entryExists(at: session.legacyMarkerURL, fileManager: fileManager)) == true
    let hasQuarantine = (try? entryExists(at: session.legacyQuarantineURL, fileManager: fileManager)) == true
    guard hasProcess || hasQuarantine else {
      return .invalid(session: session)
    }

    var quarantineRecord: DuckDuckGoSessionRecord?
    if hasQuarantine {
      guard isRegularFileAndNotSymbolicLink(session.legacyQuarantineURL, fileManager: fileManager),
        let data = try? Data(contentsOf: session.legacyQuarantineURL),
        let marker = try? JSONDecoder().decode(LegacyQuarantineMarker.self, from: data),
        marker.schemaVersion == 1,
        marker.identifier == session.identifier,
        marker.processIdentifier.map({ $0 > 0 }) ?? true
      else {
        return .invalid(session: session)
      }
      quarantineRecord = marker.asSessionRecord()
    }

    var processRecord: DuckDuckGoSessionRecord?
    if hasProcess {
      guard isRegularFileAndNotSymbolicLink(session.legacyMarkerURL, fileManager: fileManager),
        let data = try? Data(contentsOf: session.legacyMarkerURL),
        let marker = try? JSONDecoder().decode(LegacyProcessMarker.self, from: data),
        marker.schemaVersion == 1,
        marker.identifier == session.identifier,
        marker.processIdentifier > 0
      else {
        return .invalid(session: session)
      }
      processRecord = marker.asSessionRecord()
    }

    guard let resolved = processRecord ?? quarantineRecord else {
      return .invalid(session: session)
    }
    return .valid(DuckDuckGoManagedSessionRecord(session: session, record: resolved))
  }

  private func derivedSession(identifier: UUID) -> DuckDuckGoManagedSession {
    let sessionDirectory = rootDirectory.appending(path: identifier.uuidString)
    return DuckDuckGoManagedSession(
      identifier: identifier,
      sessionDirectory: sessionDirectory,
      homeDirectory: sessionDirectory.appending(path: "Home")
    )
  }

  private func createRootIfNeeded(fileManager: FileManager) throws {
    if try entryExists(at: rootDirectory, fileManager: fileManager) {
      guard isDirectoryAndNotSymbolicLink(rootDirectory, fileManager: fileManager) else {
        throw DuckDuckGoManagedStateStoreError.invalidSession
      }
    } else {
      try fileManager.createDirectory(
        at: rootDirectory,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700]
      )
    }
    try fileManager.setAttributes(
      [.posixPermissions: 0o700],
      ofItemAtPath: rootDirectory.path
    )
  }

  private func createSessionDirectories(
    session: DuckDuckGoManagedSession,
    fileManager: FileManager
  ) throws -> URL {
    var directory = session.homeDirectory
    try createSecureDirectory(directory, fileManager: fileManager)
    for component in [
      "Library",
      "Containers",
      "com.duckduckgo.macos.browser",
      "Data",
      "Library",
      "Application Support",
    ] {
      directory.append(path: component, directoryHint: .isDirectory)
      try createSecureDirectory(directory, fileManager: fileManager)
    }

    let preferences = session.homeDirectory.appending(
      path: "Library/Preferences",
      directoryHint: .isDirectory
    )
    try createSecureDirectory(preferences, fileManager: fileManager)
    return directory
  }

  private func createSecureDirectory(_ url: URL, fileManager: FileManager) throws {
    try fileManager.createDirectory(
      at: url,
      withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700]
    )
  }

  private func writePropertyList(
    _ values: [String: Any],
    to url: URL,
    fileManager: FileManager
  ) throws {
    let data = try PropertyListSerialization.data(
      fromPropertyList: values,
      format: .xml,
      options: 0
    )
    try data.write(to: url, options: [.atomic])
    try fileManager.setAttributes(
      [.posixPermissions: 0o600],
      ofItemAtPath: url.path
    )
  }

  private func entryExists(at url: URL, fileManager: FileManager) throws -> Bool {
    do {
      _ = try fileManager.attributesOfItem(atPath: url.path)
      return true
    } catch {
      let value = error as NSError
      if value.domain == NSCocoaErrorDomain,
        value.code == CocoaError.Code.fileNoSuchFile.rawValue
      {
        return false
      }
      if value.domain == NSPOSIXErrorDomain, value.code == Int(ENOENT) {
        return false
      }
      if let underlying = value.userInfo[NSUnderlyingErrorKey] as? NSError,
        underlying.domain == NSPOSIXErrorDomain,
        underlying.code == Int(ENOENT)
      {
        return false
      }
      throw error
    }
  }

  private func validateSession(
    _ session: DuckDuckGoManagedSession,
    fileManager: FileManager
  ) throws {
    guard isDirectoryAndNotSymbolicLink(rootDirectory, fileManager: fileManager),
      session == derivedSession(identifier: session.identifier),
      isDirectoryAndNotSymbolicLink(session.sessionDirectory, fileManager: fileManager)
    else {
      throw DuckDuckGoManagedStateStoreError.invalidSession
    }
  }

  private func isDirectoryAndNotSymbolicLink(
    _ url: URL,
    fileManager: FileManager
  ) -> Bool {
    guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else {
      return false
    }
    return attributes[.type] as? FileAttributeType == .typeDirectory
  }

  private func isRegularFileAndNotSymbolicLink(
    _ url: URL,
    fileManager: FileManager
  ) -> Bool {
    guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else {
      return false
    }
    return attributes[.type] as? FileAttributeType == .typeRegular
  }
}

private struct LegacyProcessMarker: Codable {
  let schemaVersion: Int
  let identifier: UUID
  let processIdentifier: Int32
  let launchDate: Date
  let applicationPath: String
  let executablePath: String

  func asSessionRecord() -> DuckDuckGoSessionRecord? {
    guard schemaVersion == 1, processIdentifier > 0 else { return nil }
    return DuckDuckGoSessionRecord(
      schemaVersion: 1,
      identifier: identifier,
      processIdentifier: processIdentifier,
      launchDate: launchDate,
      applicationPath: applicationPath,
      executablePath: executablePath
    )
  }
}

private struct LegacyQuarantineMarker: Codable {
  let schemaVersion: Int
  let identifier: UUID
  let processIdentifier: Int32?
  let launchDate: Date?
  let applicationPath: String
  let executablePath: String

  func asSessionRecord() -> DuckDuckGoSessionRecord? {
    guard schemaVersion == 1, processIdentifier.map({ $0 > 0 }) ?? true else { return nil }
    return DuckDuckGoSessionRecord(
      schemaVersion: 1,
      identifier: identifier,
      processIdentifier: processIdentifier,
      launchDate: launchDate,
      applicationPath: applicationPath,
      executablePath: executablePath
    )
  }
}

private enum LegacySessionJournalV1: Codable {
  case pending(LegacyQuarantineMarker)
  case managed(LegacyProcessMarker)

  var identifier: UUID {
    switch self {
    case .pending(let marker): marker.identifier
    case .managed(let marker): marker.identifier
    }
  }

  func asSessionRecord() -> DuckDuckGoSessionRecord? {
    switch self {
    case .pending(let marker): marker.asSessionRecord()
    case .managed(let marker): marker.asSessionRecord()
    }
  }
}
