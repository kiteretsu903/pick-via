import AppKit
import CryptoKit
import Foundation

@MainActor
final class Receiver: NSObject, NSApplicationDelegate {
  private var idleExit: Task<Void, Never>?

  func application(_ app: NSApplication, open urls: [URL]) {
    guard let bundleID = Bundle.main.bundleIdentifier, let receipts = receiptDirectory(for: bundleID) else {
      app.terminate(nil)
      return
    }
    do {
      for url in urls where url.isFileURL {
        try recordFileRead(url, receiver: bundleID, root: receipts.deletingLastPathComponent())
      }
      let record = ["receiver": [bundleID], "urls": urls.map(\.absoluteString)]
      try JSONEncoder().encode(record).write(to: receipts.appending(path: UUID().uuidString + ".json"), options: .atomic)
    } catch {
      FileHandle.standardError.write(Data("Could not save routing fixture receipt.\n".utf8))
    }
    idleExit?.cancel()
    idleExit = Task { @MainActor in
      do { try await Task.sleep(for: .seconds(15)) } catch { return }
      app.terminate(nil)
    }
  }

  private struct FileRead: Encodable {
    let receiver: String
    let url: String
    let byteCount: Int
    let sha256: String
  }

  private func recordFileRead(_ url: URL, receiver: String, root: URL) throws {
    let files = root.appending(path: "files", directoryHint: .isDirectory).resolvingSymlinksInPath()
    guard url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(files.path + "/") else { return }
    let bytes = try Data(contentsOf: url)
    let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    let record = FileRead(receiver: receiver, url: url.absoluteString, byteCount: bytes.count, sha256: digest)
    let directory = root.appending(path: "file-receipts", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try JSONEncoder().encode(record).write(to: directory.appending(path: UUID().uuidString + ".json"), options: .atomic)
  }

  private func receiptDirectory(for bundleID: String) -> URL? {
    let root = Bundle.main.bundleURL.deletingLastPathComponent()
    guard ["dev.bozhenpeng.PickVia.E2E.ReceiverWork", "dev.bozhenpeng.PickVia.E2E.ReceiverPersonal"].contains(bundleID),
      root.deletingLastPathComponent().path == "/private/tmp",
      root.lastPathComponent.range(of: #"^pickvia-e2e-policy-[a-z0-9_]+$"#, options: .regularExpression) != nil
    else { return nil }
    let directory = root.appending(path: "receipts")
    for path in [root.path, directory.path] {
      guard let physical = realpath(path, nil) else { return nil }
      defer { free(physical) }
      var info = stat()
      guard String(cString: physical) == path, lstat(path, &info) == 0,
        info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(), info.st_mode & 0o077 == 0
      else { return nil }
    }
    return directory
  }
}

@main
enum FixtureApplication {
  @MainActor
  static func main() {
    let app = NSApplication.shared
    let receiver = Receiver()
    app.delegate = receiver
    app.run()
  }
}
