#if PICKVIA_E2E_AUTOMATION
  import Darwin
  import Foundation
  import PickViaCore
  import Security

  struct E2EChromiumCopy: ApplicationLocating {
    static let environmentKey = "PICKVIA_E2E_CHROMIUM_COPY"
    private static let profileName = "PickVia E2E"
    private static let copies = [
      "com.google.Chrome": (name: "Google Chrome.app", team: "EQHXZ8M8AV"),
      "com.brave.Browser": (name: "Brave Browser.app", team: "KL8N8XSYF4"),
    ]

    private let bundleIdentifier: String
    private let application: URL
    private let parent: DirectoryIdentity
    private let bundle: DirectoryIdentity
    private let team: String
    private let signingIdentity: Data
    private let readSigningIdentity: @Sendable (URL, String, String) -> Data?

    init?(
      path: String,
      control: E2EControl,
      profileIdentifier: String?,
      readSigningIdentity: @escaping @Sendable (URL, String, String) -> Data? = Self.verifiedSigningIdentity
    ) {
      let bundleIdentifier = control.expectedBundleIdentifier
      guard let copy = Self.copies[bundleIdentifier],
        control.expectedMode == .private,
        profileIdentifier == Self.profileName,
        control.targetID == BrowserCatalog.targetID(
          bundleIdentifier: bundleIdentifier, profileIdentifier: Self.profileName, mode: .private),
        path.utf8.count <= 1_024,
        !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
      else { return nil }

      let application = URL(fileURLWithPath: path, isDirectory: true)
      let parentURL = application.deletingLastPathComponent()
      guard application.path == path,
        application.lastPathComponent == copy.name,
        parentURL.deletingLastPathComponent().path == "/private/tmp",
        parentURL.lastPathComponent.hasPrefix("pickvia-e2e-browser-copy-"),
        let parent = DirectoryIdentity(at: parentURL, requiresPrivateMode: true),
        let bundle = DirectoryIdentity(at: application),
        let signingIdentity = readSigningIdentity(application, bundleIdentifier, copy.team)
      else { return nil }
      self.bundleIdentifier = bundleIdentifier
      self.application = application
      self.parent = parent
      self.bundle = bundle
      team = copy.team
      self.signingIdentity = signingIdentity
      self.readSigningIdentity = readSigningIdentity
    }

    func applicationURL(forBundleIdentifier identifier: String) -> URL? {
      guard identifier == bundleIdentifier else {
        return WorkspaceApplicationLocator().applicationURL(forBundleIdentifier: identifier)
      }
      return isCurrent ? application : nil
    }

    func matchesBrowserInstallation(at candidate: URL, bundleIdentifier identifier: String) -> Bool {
      guard identifier == bundleIdentifier else {
        return WorkspaceApplicationLocator().matchesBrowserInstallation(at: candidate, bundleIdentifier: identifier)
      }
      let canonicalPath = application.standardizedFileURL.resolvingSymlinksInPath().path
      return candidate.isFileURL && (candidate.path == application.path || candidate.path == canonicalPath)
        && isCurrent
        && readSigningIdentity(application, bundleIdentifier, team) == signingIdentity
    }

    private var isCurrent: Bool {
      DirectoryIdentity(at: application.deletingLastPathComponent(), requiresPrivateMode: true) == parent
        && DirectoryIdentity(at: application) == bundle
    }

    private static func verifiedSigningIdentity(_ application: URL, _ bundle: String, _ team: String) -> Data? {
      var code: SecStaticCode?
      var requirement: SecRequirement?
      var information: CFDictionary?
      let expression = "anchor apple generic and identifier \"\(bundle)\" and certificate leaf[subject.OU] = \(team)"
      let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode)
      guard SecStaticCodeCreateWithPath(application as CFURL, [], &code) == errSecSuccess,
        SecRequirementCreateWithString(expression as CFString, [], &requirement) == errSecSuccess,
        let code, let requirement,
        SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess,
        SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
        let canonicalHash = (information as? [String: Any])?[kSecCodeInfoUnique as String] as? Data,
        !canonicalHash.isEmpty
      else { return nil }
      return canonicalHash
    }

    private struct DirectoryIdentity: Equatable {
      private let device: dev_t
      private let inode: ino_t
      private let mode: mode_t

      init?(at url: URL, requiresPrivateMode: Bool = false) {
        var metadata = stat()
        let physicalPath = url.withUnsafeFileSystemRepresentation { path -> String? in
          guard let path, let resolved = realpath(path, nil) else { return nil }
          defer { free(resolved) }
          return String(cString: resolved)
        }
        guard physicalPath == url.path,
          url.withUnsafeFileSystemRepresentation({ $0.map { lstat($0, &metadata) } ?? -1 }) == 0,
          metadata.st_mode & S_IFMT == S_IFDIR,
          metadata.st_uid == getuid(),
          !requiresPrivateMode || metadata.st_mode & 0o777 == 0o700
        else { return nil }
        device = metadata.st_dev
        inode = metadata.st_ino
        mode = metadata.st_mode
      }
    }
  }
#endif
