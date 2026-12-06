import CryptoKit
import Darwin
import Foundation

public struct DiscoveredProfile: Equatable, Sendable {
  public let identifier: String
  public let displayName: String
  public let directoryURL: URL?
  public let directoryBinding: String?
  public let launchIdentifier: String
  public let isDefault: Bool

  public init(
    identifier: String,
    displayName: String,
    directoryURL: URL?,
    launchIdentifier: String? = nil,
    isDefault: Bool = false
  ) {
    self.init(
      identifier: identifier, displayName: displayName, directoryURL: directoryURL,
      launchIdentifier: launchIdentifier, isDefault: isDefault,
      directoryBinding: BrowserProfileDirectoryIdentity.identifier(forProfilePath: directoryURL?.path))
  }

  init(
    identifier: String, displayName: String, directoryURL: URL?,
    launchIdentifier: String?, isDefault: Bool, directoryBinding: String?
  ) {
    self.identifier = identifier
    self.displayName = displayName
    self.directoryURL = directoryURL
    self.directoryBinding = directoryBinding
    self.launchIdentifier = launchIdentifier ?? identifier
    self.isDefault = isDefault
  }
}

public enum ChromiumProfileParser {
  public static func parse(data: Data, baseDirectory: URL) throws -> [DiscoveredProfile] {
    guard baseDirectory.isFileURL, (baseDirectory.path as NSString).isAbsolutePath else {
      throw ChromiumProfileParserError.invalidBaseDirectory
    }
    return try parse(data: data, baseDirectory: Optional(baseDirectory.standardizedFileURL))
  }

  private static func parse(data: Data, baseDirectory: URL?) throws -> [DiscoveredProfile] {
    let value = try JSONSerialization.jsonObject(with: data)
    guard
      let root = value as? [String: Any],
      let profile = root["profile"] as? [String: Any],
      let infoCache = profile["info_cache"] as? [String: Any]
    else {
      return []
    }

    return infoCache.compactMap { identifier, value in
      guard
        isSafeProfileIdentifier(identifier, baseDirectory: baseDirectory),
        let metadata = value as? [String: Any],
        let displayName = metadata["name"] as? String,
        !displayName.isEmpty
      else {
        return nil
      }
      return DiscoveredProfile(
        identifier: identifier,
        displayName: displayName,
        directoryURL: baseDirectory?.appending(
          path: identifier,
          directoryHint: .isDirectory
        ),
        isDefault: identifier == "Default"
      )
    }
    .sorted { $0.identifier < $1.identifier }
  }

  static func isSafeProfileIdentifier(
    _ identifier: String,
    baseDirectory: URL? = nil
  ) -> Bool {
    guard
      !identifier.isEmpty,
      identifier != ".",
      identifier != "..",
      !identifier.contains("/"),
      !identifier.contains("\\"),
      !(identifier as NSString).isAbsolutePath,
      !identifier.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { return false }
    guard let baseDirectory else { return true }
    let candidate = baseDirectory.appending(
      path: identifier,
      directoryHint: .isDirectory
    ).standardizedFileURL
    return candidate.lastPathComponent == identifier
      && candidate.deletingLastPathComponent().standardizedFileURL.path == baseDirectory.path
  }
}

public enum ChromiumProfileParserError: Error, Equatable, Sendable {
  case invalidBaseDirectory
}

public enum FirefoxProfileParser {
  public static func parse(text: String, baseDirectory: URL) throws -> [DiscoveredProfile] {
    var sections: [(name: String, values: [String: String])] = []
    var currentSectionName: String?
    var currentValues: [String: String] = [:]

    func appendCurrentSection() {
      guard let name = currentSectionName else { return }
      sections.append((name: name, values: currentValues))
    }

    for rawLine in text.components(separatedBy: .newlines) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      guard !line.isEmpty, !line.hasPrefix(";") && !line.hasPrefix("#") else {
        continue
      }
      if line.hasPrefix("[") && line.hasSuffix("]") {
        appendCurrentSection()
        currentSectionName = String(line.dropFirst().dropLast())
        currentValues = [:]
        continue
      }
      guard currentSectionName != nil, let separator = line.firstIndex(of: "=") else {
        continue
      }
      let key = line[..<separator].trimmingCharacters(in: .whitespaces)
      let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
      currentValues[key] = value
    }
    appendCurrentSection()

    let parsedProfiles = try sections.compactMap { section -> ParsedFirefoxProfile? in
      guard isNumericProfileSection(section.name) else { return nil }
      let values = section.values
      guard
        let name = values["Name"],
        !name.isEmpty,
        let path = values["Path"],
        !path.isEmpty,
        let isRelative = values["IsRelative"],
        isRelative == "0" || isRelative == "1"
      else {
        throw FirefoxProfileParserError.malformedProfileSection
      }

      let directoryURL: URL
      if isRelative == "1" {
        guard !(path as NSString).isAbsolutePath else {
          throw FirefoxProfileParserError.malformedProfileSection
        }
        directoryURL = baseDirectory.appending(path: path, directoryHint: .isDirectory)
      } else if (path as NSString).isAbsolutePath {
        directoryURL = URL(fileURLWithPath: path, isDirectory: true)
      } else {
        throw FirefoxProfileParserError.malformedProfileSection
      }

      // Normalize URL components without rewriting physical macOS paths such as
      // /private/tmp to /tmp; the launcher validates the physical path itself.
      let normalizedURL = directoryURL.standardized
      return ParsedFirefoxProfile(
        identifier: FirefoxProfileIdentity.identifier(for: normalizedURL),
        displayName: name,
        directoryURL: normalizedURL,
        launchIdentifier: name,
        isLegacyDefault: values["Default"] == "1"
      )
    }

    let installDefaultValues = sections.compactMap { section -> String? in
      guard isInstallSection(section.name) else { return nil }
      return section.values["Default"]
    }
    let installDefaultURLs = installDefaultValues.compactMap {
      normalizedInstallDefaultURL(path: $0, baseDirectory: baseDirectory)
    }
    let uniqueInstallDefaultPaths = Set(installDefaultURLs.map(\.path))

    let defaultPath: String?
    if !installDefaultValues.isEmpty {
      // The install hash cannot be mapped safely from profiles.ini alone. A
      // single distinct, valid install default is nevertheless unambiguous;
      // differing or malformed install entries must not cause absorption.
      defaultPath =
        installDefaultURLs.count == installDefaultValues.count
          && uniqueInstallDefaultPaths.count == 1
        ? uniqueInstallDefaultPaths.first : nil
    } else {
      let legacyDefaultPaths = Set(
        parsedProfiles.filter(\.isLegacyDefault).map(\.directoryURL.path)
      )
      defaultPath = legacyDefaultPaths.count == 1 ? legacyDefaultPaths.first : nil
    }

    return parsedProfiles.map { profile in
      DiscoveredProfile(
        identifier: profile.identifier,
        displayName: profile.displayName,
        directoryURL: profile.directoryURL,
        launchIdentifier: profile.launchIdentifier,
        isDefault: profile.directoryURL.path == defaultPath
      )
    }
    .sorted { $0.identifier < $1.identifier }
  }

  private static func isNumericProfileSection(_ name: String) -> Bool {
    guard name.hasPrefix("Profile") else { return false }
    let suffix = name.dropFirst("Profile".count)
    return !suffix.isEmpty
      && suffix.unicodeScalars.allSatisfy { (48...57).contains($0.value) }
  }

  private static func isInstallSection(_ name: String) -> Bool {
    name.hasPrefix("Install") && name.count > "Install".count
  }

  private static func normalizedInstallDefaultURL(
    path: String,
    baseDirectory: URL
  ) -> URL? {
    guard !path.isEmpty, !(path as NSString).isAbsolutePath else { return nil }
    return baseDirectory.appending(path: path, directoryHint: .isDirectory).standardized
  }
}

private struct ParsedFirefoxProfile {
  let identifier: String
  let displayName: String
  let directoryURL: URL
  let launchIdentifier: String
  let isLegacyDefault: Bool
}

public enum FirefoxProfileParserError: Error, Equatable, Sendable {
  case malformedProfileSection
}

public enum FirefoxProfileIdentity {
  public static let prefix = "firefox-profile-v1:"

  public static func identifier(for directoryURL: URL) -> String {
    identifier(forNormalizedPath: directoryURL.standardizedFileURL.path)
  }

  public static func isOpaqueIdentifier(_ value: String) -> Bool {
    guard value.hasPrefix(prefix) else { return false }
    let digest = value.dropFirst(prefix.count)
    let lowercaseHex = Set("0123456789abcdef")
    return digest.count == SHA256.byteCount * 2
      && digest.allSatisfy(lowercaseHex.contains)
  }

  static func identifier(forNormalizedPath path: String) -> String {
    let digest = SHA256.hash(data: Data(path.utf8))
    let hexadecimal = digest.map { String(format: "%02x", $0) }.joined()
    return prefix + hexadecimal
  }
}

public enum BrowserProfileDirectoryIdentity {
  private static let prefix = "chromium-profile-v1:"

  static func isOpaqueIdentifier(_ value: String) -> Bool {
    let digest = value.utf8.dropFirst(prefix.utf8.count)
    return value.hasPrefix(prefix) && digest.count == SHA256.byteCount * 2
      && digest.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }

  public static func identifier(forProfilePath path: String?) -> String? {
    guard let path, (path as NSString).isAbsolutePath else { return nil }
    return path.withCString { name in
      guard let resolved = realpath(name, nil) else { return nil }
      defer { free(resolved) }
      var metadata = stat()
      guard String(cString: resolved) == path, lstat(name, &metadata) == 0,
        metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR)
      else { return nil }
      return identifier(path: path, device: UInt64(bitPattern: Int64(metadata.st_dev)), inode: metadata.st_ino)
    }
  }

  static func identifier(path: String, device: UInt64, inode: UInt64) -> String {
    let profile = "\(path)\u{0}\(device)\u{0}\(inode)"
    let digest = SHA256.hash(data: Data(profile.utf8))
    // Preserve previously saved Chromium bindings. Gecko uses the same directory proof.
    return prefix + digest.map { String(format: "%02x", $0) }.joined()
  }
}
