import Foundation

// UserDefaults is thread-safe. Discovery and launch planning run outside the main actor.
package final class ProfileFolderAccess: @unchecked Sendable {
  package enum Owner: String { case resident, settings }

  private let owner: Owner
  private let defaults: UserDefaults
  private let home: URL

  package init(defaults: UserDefaults, owner: Owner, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
    self.owner = owner
    self.defaults = defaults
    self.home = home.resolvingSymlinksInPath()
  }

  private func key(_ id: String) -> String { "profileFolderBookmark." + owner.rawValue + "." + id }

  package func folder(for id: String) -> URL? {
    guard let path = BrowserDescriptor.descriptor(forBundleIdentifier: id)?.profileRoot else { return nil }
    return home.appending(path: path, directoryHint: .isDirectory)
  }

  package func hasBookmark(for id: String) -> Bool {
    defaults.data(forKey: key(id)) != nil
  }

  package func forget(_ id: String) {
    defaults.removeObject(forKey: key(id))
  }

  // A selection grants access to the known profile root. It never changes the discovery or launch path.
  private func matches(_ url: URL, id: String) -> Bool {
    guard url.isFileURL, let expected = folder(for: id) else { return false }
    return url.standardizedFileURL.path == expected.path
      && url.resolvingSymlinksInPath().path == expected.path
      && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
  }

  package func bookmark(for selection: URL, id: String) throws -> Data? {
    guard matches(selection, id: id) else { return nil }
    return try selection.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
  }

  package func save(_ bookmark: Data, for id: String) {
    defaults.set(bookmark, forKey: key(id))
  }

  // App-scoped bookmarks belong to one signed executable. The settings helper sends
  // an implicit scope over its existing pipe so the resident can issue its own bookmark.
  package func receive(_ transfer: Data, for id: String) throws {
    var stale = false
    let url = try URL(
      resolvingBookmarkData: transfer, options: [.withoutUI, .withoutMounting],
      relativeTo: nil, bookmarkDataIsStale: &stale)
    defer { url.stopAccessingSecurityScopedResource() }
    guard !stale, let data = try bookmark(for: url, id: id) else { throw CocoaError(.fileReadNoPermission) }
    save(data, for: id)
  }

  // A moved or expired bookmark must not redirect a scan. The normal read can still succeed
  // independently, e.g. after the user has changed System Settings.
  package func startAccess(for id: String) -> URL? {
    guard let data = defaults.data(forKey: key(id)) else { return nil }
    var stale = false
    guard let url = try? URL(
      resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
      relativeTo: nil, bookmarkDataIsStale: &stale
    ), !stale, url.startAccessingSecurityScopedResource() else { return nil }
    guard matches(url, id: id) else {
      url.stopAccessingSecurityScopedResource()
      return nil
    }
    return url
  }
}
