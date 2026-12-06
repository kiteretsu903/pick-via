import AppKit
import CryptoKit
import Darwin
import Foundation
import os

@MainActor
final class SandboxedFileReceiver: NSObject, NSApplicationDelegate {
  private let logger = Logger(subsystem: "dev.bozhenpeng.PickVia.E2E.FileAccess", category: "Sandbox")
  private let root: URL
  private let run: String
  private var exitTask: Task<Void, Never>?

  init?(bundle: Bundle) {
    guard
      let run = bundle.object(forInfoDictionaryKey: "PickViaFileProbeRun") as? String,
      let uuid = UUID(uuidString: run), uuid.uuidString == run,
      bundle.bundleIdentifier == "dev.bozhenpeng.PickVia.E2E.ReceiverWork"
    else { return nil }
    self.run = run
    root = bundle.bundleURL.resolvingSymlinksInPath().deletingLastPathComponent().appending(path: "files")
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    if CommandLine.arguments.dropFirst() == ["--probe-without-document"] {
      report("baseline \(signature(of: root.appending(path: "Probe document.md"))) \(signature(of: root.appending(path: "Outside control.txt")))")
    }
    scheduleExit()
  }

  func application(_ app: NSApplication, open urls: [URL]) {
    guard urls.count == 1, let url = urls.first, url.isFileURL else {
      report("unexpected")
      return
    }
    let opened = url.standardizedFileURL.path
    let document = root.appending(path: "Probe document.md").path
    let outside = root.appending(path: "Outside control.txt")
    if opened == document {
      report("document \(url.absoluteString) \(signature(of: url)) \(signature(of: outside))")
    } else if opened == root.appending(path: "Platform control.md").path {
      report("platform-document \(url.absoluteString) \(signature(of: url)) \(signature(of: outside))")
    } else {
      report("unexpected")
    }
    scheduleExit()
  }

  private func signature(of url: URL) -> String {
    let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
    if descriptor < 0 {
      let code = errno
      return code == EACCES || code == EPERM ? "denied" : "open-error-\(code)"
    }
    let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    do {
      guard let bytes = try file.read(upToCount: 512), !bytes.isEmpty, bytes.count < 512 else {
        return "unexpected-size"
      }
      return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    } catch {
      return "read-error"
    }
  }

  private func report(_ status: String) {
    logger.notice("PICKVIA_FILE_PROBE \(self.run, privacy: .public) \(status, privacy: .public)")
  }

  private func scheduleExit() {
    exitTask?.cancel()
    exitTask = Task { @MainActor in
      do { try await Task.sleep(for: .seconds(2)) } catch { return }
      NSApp.terminate(nil)
    }
  }
}

@main
enum SandboxedFileApplication {
  @MainActor
  static func main() {
    guard let receiver = SandboxedFileReceiver(bundle: .main) else { return }
    let app = NSApplication.shared
    app.delegate = receiver
    app.run()
  }
}
