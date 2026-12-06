import AppKit
import Darwin
import Foundation

@MainActor
final class SourceApp: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ note: Notification) {
    let arguments = CommandLine.arguments
    let modes = ["direct", "alternate-direct", "unlisted-direct", "nonmatching-direct", "waiting", "exited"]
    guard arguments.count == 3, modes.contains(arguments[2]) else { exit(2) }
    let picker = URL(filePath: arguments[1], directoryHint: .isDirectory)
    let root = Bundle.main.bundleURL.deletingLastPathComponent()
    guard root.deletingLastPathComponent().path == "/private/tmp",
      root.lastPathComponent.hasPrefix("pickvia-e2e-policy-"),
      root.resolvingSymlinksInPath() == root.standardizedFileURL,
      picker.lastPathComponent == "PickVia E2E.app",
      Bundle(url: picker)?.bundleIdentifier == "dev.bozhenpeng.PickVia.E2E"
    else { exit(2) }
    let mode = arguments[2]
    let host = mode == "nonmatching-direct" ? "ordinary-source.fixture.invalid" : "source-app.fixture.invalid"
    guard let input = URL(string: "https://\(host)/\(mode)?q=a%2Bb&tag=x&tag=y#exact") else { exit(2) }

    if mode.hasSuffix("direct") {
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.activates = false
      NSWorkspace.shared.open([input], withApplicationAt: picker, configuration: configuration) { _, error in
        if error != nil { exit(3) }
      }
      return
    }

    let command = Process()
    command.executableURL = URL(filePath: "/usr/bin/open")
    command.arguments = mode == "waiting"
      ? ["-g", "-W", "-a", picker.path, input.absoluteString]
      : ["-g", "-a", picker.path, input.absoluteString]
    do {
      try command.run()
      if mode == "exited" {
        command.waitUntilExit()
        guard command.terminationStatus == 0 else { exit(4) }
        try Data().write(to: root.appending(path: "source-exited-child-exited"), options: .withoutOverwriting)
      }
    } catch { exit(4) }
  }
}

@main
enum FixtureApp {
  @MainActor static func main() {
    let app = NSApplication.shared
    let source = SourceApp()
    app.delegate = source
    app.run()
  }
}
