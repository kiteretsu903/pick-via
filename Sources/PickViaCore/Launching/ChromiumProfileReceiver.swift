import Darwin
import Foundation
#if PICKVIA_E2E_AUTOMATION
  import Security
#endif

package enum ChromiumProfileReceiverError: Error, Equatable {
  #if PICKVIA_E2E_AUTOMATION
    case restartBrowser
  #endif
  case managedDataDirectory
  case managedPrivateBrowsing

  package var userMessage: String {
    switch self {
    #if PICKVIA_E2E_AUTOMATION
      case .restartBrowser: "PickVia couldn’t verify the browser using this profile. Quit that browser and try again."
    #endif
    case .managedDataDirectory: "Browser management settings prevent PickVia from verifying this profile’s location."
    case .managedPrivateBrowsing: "PickVia couldn’t confirm that browser management settings allow a private window."
    }
  }
}

enum ChromiumProfileReceiver {
  #if PICKVIA_E2E_AUTOMATION
    enum State: Equatable {
      case cold
      case running(processIdentifier: Int32)
    }

    static func current(application: URL, userDataDirectory: URL) -> State? {
    let lockPath = userDataDirectory.appending(path: "SingletonLock").path
    let owner: String
    do {
      owner = try FileManager.default.destinationOfSymbolicLink(atPath: lockPath)
    } catch {
      var status = stat()
      guard lstat(lockPath, &status) != 0, errno == ENOENT else { return nil }
      return coldState(userDataDirectory: userDataDirectory)
    }
    // Chromium publishes the PID of the process receiving this data directory's commands.
    guard let delimiter = owner.lastIndex(of: "-"),
      let pid = Int32(owner[owner.index(after: delimiter)...]), pid > 0
    else { return nil }
    if kill(pid, 0) == 0 {
      guard matchesInstalledSignature(processIdentifier: pid, path: canonicalPath(application)),
        socketPeer(in: userDataDirectory) == pid,
        let bundleID = Bundle(url: application)?.bundleIdentifier,
        let arguments = processArguments(pid),
        argumentsMatchDataDirectory(arguments,
          defaultRoot: defaultDataDirectory(bundleIdentifier: bundleID), selectedRoot: userDataDirectory)
      else { return nil }
      return .running(processIdentifier: pid)
    }
    guard errno == ESRCH else { return nil }
    if coldState(userDataDirectory: userDataDirectory) == .cold { return .cold }

    // Chromium can recover its own local lock after an unclean exit.
    guard let hostname = localHostname(), owner[..<delimiter].utf8.elementsEqual(hostname.utf8),
      owner[owner.index(after: delimiter)...] == String(pid),
      let link = socketLink(in: userDataDirectory),
      let cookieValue = UInt64(link.cookie), String(cookieValue) == link.cookie,
      let folder = socketDirectory(for: link.endpoint),
      probeSocket(at: link.endpoint, type: SOCK_DGRAM) == .orphaned,
      let currentLink = socketLink(in: userDataDirectory),
      currentLink.endpoint.utf8.elementsEqual(link.endpoint.utf8), currentLink.cookie == link.cookie,
      let currentFolder = socketDirectory(for: currentLink.endpoint),
      currentFolder.st_dev == folder.st_dev, currentFolder.st_ino == folder.st_ino,
      let currentOwner = try? FileManager.default.destinationOfSymbolicLink(atPath: lockPath),
      currentOwner.utf8.elementsEqual(owner.utf8),
      kill(pid, 0) != 0, errno == ESRCH
    else { return nil }
    return .cold
  }

  private struct SocketLink {
    let endpoint: String
    let cookie: String
  }

  private enum SocketProbe: Equatable {
    case peer(pid_t)
    case orphaned
    case unverified
  }

  private static func localHostname() -> String? {
    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    guard gethostname(&hostname, hostname.count) == 0,
      let end = hostname.firstIndex(of: 0), end > 0
    else { return nil }
    return String(bytes: hostname[..<end].map(UInt8.init(bitPattern:)), encoding: .utf8)
  }

  private static func socketPeer(in root: URL) -> pid_t? {
    let socket = root.appending(path: "SingletonSocket")
    return socketPeer(at: socketLink(in: root)?.endpoint ?? socket.path)
  }

  private static func socketLink(in root: URL) -> SocketLink? {
    let files = FileManager.default
    guard let destination = try? files.destinationOfSymbolicLink(atPath: root.appending(path: "SingletonSocket").path),
      destination.hasPrefix("/"),
      let cookie = try? files.destinationOfSymbolicLink(atPath: root.appending(path: "SingletonCookie").path),
      !cookie.isEmpty,
      let peerCookie = try? files.destinationOfSymbolicLink(atPath: URL(filePath: destination)
        .deletingLastPathComponent().appending(path: "SingletonCookie").path),
      cookie.utf8.elementsEqual(peerCookie.utf8)
    else { return nil }
    return SocketLink(endpoint: destination, cookie: cookie)
  }

  private static func socketDirectory(for endpoint: String) -> stat? {
    let suffix = "/SingletonSocket"
    guard endpoint.hasSuffix(suffix) else { return nil }
    let directory = String(endpoint.dropLast(suffix.count))
    var status = stat()
    guard lstat(directory, &status) == 0, status.st_mode & S_IFMT == S_IFDIR,
      status.st_uid == getuid(), status.st_mode & 0o777 == 0o700
    else { return nil }
    return status
  }

  static func socketPeer(at path: String) -> pid_t? {
    guard case .peer(let pid) = probeSocket(at: path, type: SOCK_STREAM) else { return nil }
    return pid
  }

  private static func probeSocket(at path: String, type: Int32) -> SocketProbe {
    var status = stat()
    guard lstat(path, &status) == 0, status.st_mode & S_IFMT == S_IFSOCK, status.st_uid == getuid()
    else { return .unverified }
    let bytes = path.utf8
    guard let pathOffset = MemoryLayout<sockaddr_un>.offset(of: \.sun_path),
      pathOffset + bytes.count <= SOCK_MAXADDRLEN
    else { return .unverified }
    let length = pathOffset + bytes.count
    // Darwin accepts paths longer than the fixed-size SDK sockaddr_un member.
    var address = [UInt8](repeating: 0, count: length)
    address[0] = UInt8(length)
    address[1] = UInt8(AF_UNIX)
    address.replaceSubrange(pathOffset..<length, with: bytes)

    let descriptor = Darwin.socket(AF_UNIX, type, 0)
    guard descriptor >= 0 else { return .unverified }
    defer { close(descriptor) }
    guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
      fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0
    else { return .unverified }
    let connected = address.withUnsafeBytes {
      connect(descriptor, $0.baseAddress?.assumingMemoryBound(to: sockaddr.self), socklen_t(length))
    }
    guard connected == 0 else {
      // XNU checks socket type before stream backlog or listen state.
      // Only a datagram probe distinguishes an orphaned socket from a busy stream.
      guard type == SOCK_DGRAM, errno == ECONNREFUSED else { return .unverified }
      var current = stat()
      guard lstat(path, &current) == 0, current.st_dev == status.st_dev, current.st_ino == status.st_ino,
        current.st_mode == status.st_mode, current.st_uid == status.st_uid
      else { return .unverified }
      return .orphaned
    }
    // The kernel identifies the listening process. The probe sends no bytes.
    guard type == SOCK_STREAM else { return .unverified }
    var peer: pid_t = 0
    var size = socklen_t(MemoryLayout<pid_t>.size)
    guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &peer, &size) == 0,
      size == MemoryLayout<pid_t>.size, peer > 0
    else { return .unverified }
    return .peer(peer)
  }

  private static func coldState(userDataDirectory: URL) -> State? {
    let socketPath = userDataDirectory.appending(path: "SingletonSocket").path
    // An existing transport can receive commands even if the lock is missing.
    var status = stat()
    if lstat(socketPath, &status) != 0 {
      return errno == ENOENT ? .cold : nil
    }
    guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: socketPath),
      destination.hasPrefix("/")
    else { return nil }
    return stat(destination, &status) != 0 && errno == ENOENT ? .cold : nil
    }
  #endif

  static func allowsManagedDataDirectory(bundleIdentifier: String, selectedRoot: URL) -> Bool {
    let key = "UserDataDir" as CFString
    let domain = policyDomain(bundleIdentifier) as CFString
    guard CFPreferencesAppValueIsForced(key, domain) else { return true }
    return matchesManagedDataDirectory(
      CFPreferencesCopyAppValue(key, domain) as? String, selectedRoot: selectedRoot)
  }

  static func policyDomain(_ bundleIdentifier: String) -> String {
    if bundleIdentifier.hasPrefix("com.google.Chrome.") { return "com.google.Chrome" }
    if isEdge(bundleIdentifier) {
      return "com.microsoft.Edge"
    }
    return bundleIdentifier
  }

  static func allowsManagedPrivateBrowsing(bundleIdentifier: String) -> Bool {
    let domain = policyDomain(bundleIdentifier) as CFString
    return allowsPrivateBrowsing(bundleIdentifier: bundleIdentifier, synchronized: CFPreferencesAppSynchronize(domain)) { key in
      let preference = key as CFString
      guard CFPreferencesAppValueIsForced(preference, domain) else { return nil }
      return CFPreferencesCopyAppValue(preference, domain) ?? NSNull()
    }
  }

  static func allowsPrivateBrowsing(
    bundleIdentifier: String, synchronized: Bool, forcedValue: (String) -> Any?
  ) -> Bool {
    guard synchronized else { return false }
    let edge = isEdge(bundleIdentifier)
    let availability = edge ? "InPrivateModeAvailability" : "IncognitoModeAvailability"
    if let value = forcedValue(availability) {
      guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(),
        !CFNumberIsFloatType(number)
      else { return false }
      return number == 0 || number == 2
    }
    if !edge, let legacy = forcedValue("IncognitoEnabled") {
      guard let flag = legacy as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else { return false }
      return flag.boolValue
    }
    return true
  }

  private static func isEdge(_ identifier: String) -> Bool {
    identifier == "com.microsoft.edgemac" || identifier.hasPrefix("com.microsoft.edgemac.")
  }

  static func matchesManagedDataDirectory(_ setting: String?, selectedRoot: URL) -> Bool {
    guard let setting, setting.hasPrefix("/"), !setting.contains("${") else { return false }
    return isSamePhysicalDirectory(setting, as: selectedRoot)
  }

  private static func isSamePhysicalDirectory(_ path: String, as selectedRoot: URL) -> Bool {
    guard let resolved = realPath(path) else { return false }
    return resolved == realPath(selectedRoot.path)
  }

  private static func realPath(_ path: String) -> String? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
  }

  static func trimArgument(_ argument: String) -> String {
    argument.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r\u{000B}\u{000C}"))
  }

  #if PICKVIA_E2E_AUTOMATION
    private static func defaultDataDirectory(bundleIdentifier: String) -> URL? {
      guard let descriptor = BrowserDescriptor.descriptor(forBundleIdentifier: bundleIdentifier),
        case .chromium(let root) = descriptor.profileStrategy
      else { return nil }
      return FileManager.default.homeDirectoryForCurrentUser.appending(path: root, directoryHint: .isDirectory)
    }

    static func argumentsMatchDataDirectory(_ arguments: [String], defaultRoot: URL?, selectedRoot: URL) -> Bool {
      let switchName = "user-data-dir"
      let declarations = arguments.dropFirst().map(trimArgument).prefix { $0 != "--" }
        .compactMap { argument -> Substring? in
          guard argument.hasPrefix("-") else { return nil }
          let option = argument.dropFirst(argument.hasPrefix("--") ? 2 : 1)
          return option == switchName || option.hasPrefix(switchName + "=") ? option : nil
        }
      if declarations.isEmpty {
        return defaultRoot.map { isSamePhysicalDirectory($0.path, as: selectedRoot) } == true
      }
      guard declarations.count == 1, let value = declarations.first, value.hasPrefix(switchName + "=")
      else { return false }
      let path = String(value.dropFirst(switchName.count + 1))
      return path.hasPrefix("/") && isSamePhysicalDirectory(path, as: selectedRoot)
    }

    private static func processArguments(_ pid: pid_t) -> [String]? {
    var selectors = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&selectors, u_int(selectors.count), nil, &size, nil, 0) == 0,
      size > MemoryLayout<Int32>.size, size <= 1024 * 1024
    else { return nil }
    var buffer = [UInt8](repeating: 0, count: size)
    let status = buffer.withUnsafeMutableBytes {
      sysctl(&selectors, u_int(selectors.count), $0.baseAddress, &size, nil, 0)
    }
    guard status == 0, size > MemoryLayout<Int32>.size, size <= buffer.count else { return nil }
    let count = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
    let content = buffer[MemoryLayout<Int32>.size..<size]
    guard count > 0, count <= content.count, let executableEnd = content.firstIndex(of: 0)
    else { return nil }
    let values = content[content.index(after: executableEnd)...].drop(while: { $0 == 0 })
      .split(separator: 0, maxSplits: count, omittingEmptySubsequences: false)
    guard values.count == count + 1 else { return nil }
    return values.prefix(count).map { String(decoding: $0, as: UTF8.self) }
  }

  private static func matchesInstalledSignature(processIdentifier: Int32, path: String) -> Bool {
    let attributes = [kSecGuestAttributePid as String: NSNumber(value: processIdentifier)] as CFDictionary
    var guest: SecCode?
    var diskCode: SecStaticCode?
    var diskPath: CFURL?
    // Dynamic validation checks that the kernel's code directory still matches the code on disk.
    guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess,
      let guest,
      SecCodeCheckValidity(guest, [], nil) == errSecSuccess,
      SecCodeCopyStaticCode(guest, [], &diskCode) == errSecSuccess,
      let diskCode,
      SecCodeCopyPath(diskCode, [], &diskPath) == errSecSuccess,
      let diskPath
    else { return false }
    return canonicalPath(diskPath as URL) == path
  }

    private static func canonicalPath(_ application: URL) -> String {
      application.standardizedFileURL.resolvingSymlinksInPath().path
    }
  #endif
}
