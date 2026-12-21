#if PICKVIA_E2E_AUTOMATION
  import AppKit
  import Foundation
  import PickViaCore

  /// Delivers synthetic inputs to two disposable native receivers, without
  /// opening a production browser or changing macOS defaults or login items.
  package struct E2EPolicyFixtures: BrowserDiscovering, MailDiscovering, RouteLaunching {
    private struct Receiver: Sendable {
      let fixtureBundleID: String
      let browserBundleID: String
      let name: String
      let appURL: URL
    }

    private let receivers: [Receiver]
    private let filesRoot: URL

    package init?(control: E2EControl) {
      var receivers: [Receiver] = []
      for (role, browserID) in [("Work", "com.google.Chrome"), ("Personal", "com.microsoft.edgemac")] {
        let identifier = "dev.bozhenpeng.PickVia.E2E.Receiver" + role
        let name = role + " Receiver"
        let app = control.applicationSupportDirectory.appending(path: name + ".app", directoryHint: .isDirectory)
        let executable = app.appending(path: "Contents/MacOS/Receiver")
        guard app.resolvingSymlinksInPath() == app.standardizedFileURL,
          let bundle = Bundle(url: app), bundle.bundleIdentifier == identifier,
          bundle.executableURL?.standardizedFileURL == executable.standardizedFileURL,
          executable.resolvingSymlinksInPath() == executable.standardizedFileURL,
          FileManager.default.isExecutableFile(atPath: executable.path)
        else { return nil }
        receivers.append(Receiver(fixtureBundleID: identifier, browserBundleID: browserID, name: name, appURL: app))
      }
      self.receivers = receivers
      filesRoot = control.applicationSupportDirectory.appending(path: "files", directoryHint: .isDirectory)
    }

    package var fileCatalog: FileCatalog {
      let receivers = receivers
      let paths = receivers.map(\.appURL)
      let candidates: @Sendable (String) -> [URL] = { suffix in
        switch suffix {
        case "md", "markdown": Array(paths.prefix(1))
        case "html": Array(paths.suffix(1))
        default: paths
        }
      }
      return FileCatalog(lookup: { candidates($0.pathExtension.lowercased()) },
        lookupType: { candidates($0.preferredFilenameExtension ?? "") },
        applicationURL: { id in receivers.first { $0.fixtureBundleID == id }?.appURL },
        allowedPaths: Set(paths), allowsInput: { [self] in isFileFixture($0) })
    }

    package func scanResult() -> BrowserScanResult {
      let browsers = receivers.map { receiver in
        DiscoveredBrowser(application: RoutedApplication(
          id: receiver.browserBundleID, displayName: receiver.name, bundleIdentifier: receiver.browserBundleID,
          capabilities: [.browser(family: .chromium, isAvailable: true)], applicationURL: receiver.appURL),
          profiles: [], metadataStatus: .notApplicable, privateModeIsAvailable: false)
      }
      return BrowserScanResult(browsers: browsers)
    }

    package func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
      BrowserCatalog.reconcile(discovered: discovered, with: config)
    }

    package func fastApplicationLocation(
      forBundleIdentifier bundleIdentifier: String
    ) -> (applicationURL: URL, executableURL: URL?)? {
      receivers.first { $0.browserBundleID == bundleIdentifier }.map { ($0.appURL, nil) }
    }

    package func fastApplicationURL(forBundleIdentifier bundleIdentifier: String) -> URL? {
      receivers.first { $0.fixtureBundleID == bundleIdentifier }?.appURL
    }

    package func scanResult() -> MailScanResult {
      MailScanResult(applications: receivers.map {
        DiscoveredMailApplication(bundleIdentifier: $0.fixtureBundleID, displayName: $0.name, applicationURL: $0.appURL)
      })
    }

    package func reconcile(_ scan: MailScanResult, with config: PickViaConfig) -> PickViaConfig {
      MailCatalog.reconcile(scan, with: config)
    }

    package func launch(url: URL, application: RoutedApplication, target: RouteTarget,
      discoveredChromiumProfile: RouteTarget?) async throws {
      guard target.isEnabled, target.availability == .available,
        target.applicationID == application.id,
        let receiver = receivers.first(where: { Self.canonicalPath($0.appURL) == Self.canonicalPath(application.applicationURL) })
      else { throw LaunchFailure(message: "Target outside the routing fixture.") }

      switch target.capability {
      case .file:
        guard isFileFixture(url), application.id == receiver.fixtureBundleID else {
          throw LaunchFailure(message: "File outside the routing fixture.")
        }
        try await FileLauncher(catalog: fileCatalog).launch(url: url, application: application, target: target)
        return
      case .browser:
        guard application.id == receiver.browserBundleID, target.browserOptions?.mode == .normal,
          let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
          url.host?.hasSuffix(".invalid") == true || Self.webmailFixtureURLs.contains(url)
        else { throw LaunchFailure(message: "Web input outside the routing fixture.") }
      case .mail:
        guard application.id == receiver.fixtureBundleID,
          let domains = RoutingCondition.mailRecipientDomains(in: url), !domains.isEmpty,
          domains.allSatisfy({ $0.hasSuffix(".invalid") })
        else { throw LaunchFailure(message: "Mail input outside the routing fixture.") }
      default:
        throw LaunchFailure(message: "Unsupported routing fixture destination.")
      }

      let configuration = NSWorkspace.OpenConfiguration()
      configuration.activates = false
      configuration.allowsRunningApplicationSubstitution = false
      let launched = try await NSWorkspace.shared.open([url], withApplicationAt: receiver.appURL, configuration: configuration)
      guard launched.bundleIdentifier == receiver.fixtureBundleID,
        launched.bundleURL.map(Self.canonicalPath) == Self.canonicalPath(receiver.appURL)
      else { throw LaunchFailure(message: "The routing fixture received an unexpected app identity.") }
    }

    private static func canonicalPath(_ url: URL) -> String {
      url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private func isFileFixture(_ url: URL) -> Bool {
      guard RoutedFile.isLocalURL(url),
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath.removingPercentEncoding,
        !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
      else { return false }
      let root = filesRoot.standardizedFileURL.path
      return Self.canonicalPath(filesRoot) == root && Self.canonicalPath(url).hasPrefix(root + "/")
        && url.standardizedFileURL.path.hasPrefix(root + "/")
    }

    private static let standardWebmailInput =
      "mailto:fixture%2Bsales@example.invalid?to=second%40example.invalid&subject=Caf%C3%A9%20%26%20%23&body=one%0D%0Atwo%2B%25"

    private static let webmailFixtureURLs = Set(WebmailProvider.allCases.flatMap { provider in
      [standardWebmailInput,
       "mailto:?to=first%40example.invalid&cc=cc%40example.invalid&bcc=blind%40example.invalid&subject=Copies"]
        .compactMap { URL(string: $0).flatMap { try? provider.composeURL(for: $0) } }
    })
  }

  @MainActor
  package final class E2EPolicySystemSettings: DefaultHandlerServicing, LoginItemServicing {
    private struct SetupOwners: Codable {
      var owners: [String: String]
      var allowsChanges: Bool
    }
    private struct Claim: Codable { let schemes: [String] }
    private let onboardingDirectory: URL?
    package var isEnabled: Bool { false }
    package var registrationStatus: LoginItemStatus { .unavailable }

    package init(onboardingDirectory: URL? = nil) { self.onboardingDirectory = onboardingDirectory }

    package func status() -> DefaultHandlerStatus {
      guard onboardingDirectory != nil else {
        return DefaultHandlerStatus(http: .isDefault, https: .isDefault, mailto: .isDefault)
      }
      let owners = try? readOwners()
      func status(_ scheme: String) -> SchemeStatus {
        switch owners?.owners[scheme] {
        case "pickvia": .isDefault
        case "competing": .notDefault
        default: .unknown
        }
      }
      return DefaultHandlerStatus(http: status("http"), https: status("https"), mailto: status("mailto"))
    }

    package func requestDefault(for schemes: [String]) async throws {
      guard !schemes.isEmpty, schemes.allSatisfy({ ["http", "https", "mailto"].contains($0) }) else {
        throw CocoaError(.featureUnsupported)
      }
      guard let onboardingDirectory else { return }
      var owners = try readOwners()
      var record = try JSONEncoder().encode(Claim(schemes: schemes))
      record.append(10)
      let log = onboardingDirectory.appending(path: "default-claim-events.jsonl")
      if FileManager.default.fileExists(atPath: log.path) {
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: record)
      } else { try record.write(to: log, options: .withoutOverwriting) }
      guard owners.allowsChanges else { throw CocoaError(.userCancelled) }
      for scheme in schemes { owners.owners[scheme] = "pickvia" }
      try saveOwners(owners)
    }

    package func allowDefaultChangesForFixture() throws {
      var owners = try readOwners()
      owners.allowsChanges = true
      try saveOwners(owners)
    }

    package func claimsForFixture() throws -> [[String]] {
      guard let onboardingDirectory else { return [] }
      let log = onboardingDirectory.appending(path: "default-claim-events.jsonl")
      guard FileManager.default.fileExists(atPath: log.path) else { return [] }
      return try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map {
        try JSONDecoder().decode(Claim.self, from: Data($0.utf8)).schemes
      }
    }

    private func readOwners() throws -> SetupOwners {
      guard let onboardingDirectory else { throw CocoaError(.featureUnsupported) }
      let file = onboardingDirectory.appending(path: "default-ownership-fixture.json")
      let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      guard values.isRegularFile == true, values.isSymbolicLink == false,
        let size = values.fileSize, size <= 4_096 else { throw CocoaError(.fileReadCorruptFile) }
      return try JSONDecoder().decode(SetupOwners.self, from: Data(contentsOf: file))
    }

    private func saveOwners(_ owners: SetupOwners) throws {
      guard let onboardingDirectory else { throw CocoaError(.featureUnsupported) }
      try JSONEncoder().encode(owners).write(to: onboardingDirectory.appending(path: "default-ownership-fixture.json"), options: .atomic)
    }

    package func setEnabled(_ enabled: Bool) throws { throw CocoaError(.featureUnsupported) }
  }
#endif
