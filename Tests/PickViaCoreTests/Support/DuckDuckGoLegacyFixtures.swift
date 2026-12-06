import Foundation

@testable import PickViaCore

// Reproduce Process.json and Quarantine.json written by v1.3/v1.4. v1.5+ writes journals.
extension DuckDuckGoManagedStateStore {
  func writeLegacy(_ marker: DuckDuckGoManagedProcessMarker, for session: DuckDuckGoManagedSession)
    throws
  {
    try JSONEncoder().encode(marker).write(to: session.markerURL, options: .atomic)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o600], ofItemAtPath: session.markerURL.path)
  }
  func writeLegacy(
    _ marker: DuckDuckGoLaunchQuarantineMarker, for session: DuckDuckGoManagedSession
  ) throws {
    try JSONEncoder().encode(marker).write(to: session.quarantineURL, options: .atomic)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o600], ofItemAtPath: session.quarantineURL.path)
  }
}
