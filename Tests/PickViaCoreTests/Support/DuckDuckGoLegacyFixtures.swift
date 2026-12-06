import Foundation

@testable import PickViaCore

// Reproduce Process.json / Quarantine.json (v1.3/v1.4) and Session.json v1 (v1.5.x).
extension DuckDuckGoManagedStateStore {
  func writeLegacyProcess(
    identifier: UUID,
    processIdentifier: Int32,
    launchDate: Date,
    applicationPath: String = "/Applications/DuckDuckGo.app",
    executablePath: String = "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo",
    for session: DuckDuckGoManagedSession
  ) throws {
    let payload = LegacyProcessPayload(
      schemaVersion: 1,
      identifier: identifier,
      processIdentifier: processIdentifier,
      launchDate: launchDate,
      applicationPath: applicationPath,
      executablePath: executablePath
    )
    try writeSecureJSON(payload, to: session.legacyMarkerURL)
  }

  func writeLegacyQuarantine(
    identifier: UUID,
    processIdentifier: Int32?,
    launchDate: Date? = nil,
    applicationPath: String = "/Applications/DuckDuckGo.app",
    executablePath: String = "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo",
    for session: DuckDuckGoManagedSession
  ) throws {
    let payload = LegacyQuarantinePayload(
      schemaVersion: 1,
      identifier: identifier,
      processIdentifier: processIdentifier,
      launchDate: launchDate,
      applicationPath: applicationPath,
      executablePath: executablePath
    )
    try writeSecureJSON(payload, to: session.legacyQuarantineURL)
  }

  func writeLegacyJournalV1Managed(
    identifier: UUID,
    processIdentifier: Int32,
    launchDate: Date,
    applicationPath: String = "/Applications/DuckDuckGo.app",
    executablePath: String = "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo",
    for session: DuckDuckGoManagedSession
  ) throws {
    let payload = LegacyJournalV1.managed(
      LegacyProcessPayload(
        schemaVersion: 1,
        identifier: identifier,
        processIdentifier: processIdentifier,
        launchDate: launchDate,
        applicationPath: applicationPath,
        executablePath: executablePath
      )
    )
    try writeSecureJSON(payload, to: session.sessionURL)
  }

  func writeLegacyJournalV1Pending(
    identifier: UUID,
    processIdentifier: Int32?,
    launchDate: Date? = nil,
    applicationPath: String = "/Applications/DuckDuckGo.app",
    executablePath: String = "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo",
    for session: DuckDuckGoManagedSession
  ) throws {
    let payload = LegacyJournalV1.pending(
      LegacyQuarantinePayload(
        schemaVersion: 1,
        identifier: identifier,
        processIdentifier: processIdentifier,
        launchDate: launchDate,
        applicationPath: applicationPath,
        executablePath: executablePath
      )
    )
    try writeSecureJSON(payload, to: session.sessionURL)
  }

  private func writeSecureJSON<T: Encodable>(_ value: T, to url: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(value).write(to: url, options: [.atomic])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }
}

private struct LegacyProcessPayload: Codable {
  let schemaVersion: Int
  let identifier: UUID
  let processIdentifier: Int32
  let launchDate: Date
  let applicationPath: String
  let executablePath: String
}

private struct LegacyQuarantinePayload: Codable {
  let schemaVersion: Int
  let identifier: UUID
  let processIdentifier: Int32?
  let launchDate: Date?
  let applicationPath: String
  let executablePath: String
}

private enum LegacyJournalV1: Codable {
  case pending(LegacyQuarantinePayload)
  case managed(LegacyProcessPayload)
}
