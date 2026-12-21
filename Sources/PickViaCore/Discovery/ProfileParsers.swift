import CryptoKit
import Foundation

public struct DiscoveredProfile: Equatable, Sendable {
  public let identifier: String
  public let displayName: String
  public let directoryURL: URL?
  public let launchIdentifier: String
  public let isDefault: Bool

  public init(
    identifier: String,
    displayName: String,
    directoryURL: URL?,
    launchIdentifier: String? = nil,
    isDefault: Bool = false
  ) {
    self.identifier = identifier
    self.displayName = displayName
    self.directoryURL = directoryURL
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
    let entries = try data.withUnsafeBytes { rawBuffer -> [String: String] in
      let bytes = rawBuffer.bindMemory(to: UInt8.self)
      var scanner = ChromiumLocalStateScanner(bytes: bytes)
      return try scanner.parseProfileNames()
    }
    guard !entries.isEmpty else { return [] }

    return entries.compactMap { identifier, displayName in
      guard
        !displayName.isEmpty,
        isSafeProfileIdentifier(identifier, baseDirectory: baseDirectory)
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
  case malformedJSON
}

/// Strict RFC 8259 streaming UTF-8 JSON scanner that validates the full document
/// while only materializing strings under `profile.info_cache.*.name`.
private struct ChromiumLocalStateScanner {
  private static let maxDepth = 512
  private let bytes: UnsafeBufferPointer<UInt8>
  private var index: Int = 0

  init(bytes: UnsafeBufferPointer<UInt8>) {
    self.bytes = bytes
  }

  mutating func parseProfileNames() throws -> [String: String] {
    skipWhitespace()
    guard index < bytes.count else { throw ChromiumProfileParserError.malformedJSON }
    let names: [String: String]
    if bytes[index] == 0x7B {  // '{'
      names = try parseRootObject()
    } else if bytes[index] == 0x5B {  // '['
      try skipValue(depth: 0)
      names = [:]
    } else {
      throw ChromiumProfileParserError.malformedJSON
    }
    skipWhitespace()
    guard index == bytes.count else { throw ChromiumProfileParserError.malformedJSON }
    return names
  }

  private mutating func parseRootObject() throws -> [String: String] {
    index += 1  // '{'
    skipWhitespace()
    var names: [String: String] = [:]
    if index < bytes.count && bytes[index] == 0x7D {
      index += 1
      return names
    }
    while true {
      let keyToken = try scanStringToken()
      skipWhitespace()
      try expectByte(0x3A)  // ':'
      skipWhitespace()
      if keyMatches(keyToken, ascii: "profile") && currentByteIs(0x7B) {
        names = try parseProfileObject()
      } else {
        try skipValue(depth: 1)
      }
      skipWhitespace()
      guard index < bytes.count else { throw ChromiumProfileParserError.malformedJSON }
      let next = bytes[index]
      if next == 0x2C {  // ','
        index += 1
        skipWhitespace()
        continue
      }
      if next == 0x7D {  // '}'
        index += 1
        return names
      }
      throw ChromiumProfileParserError.malformedJSON
    }
  }

  private mutating func parseProfileObject() throws -> [String: String] {
    index += 1  // '{'
    skipWhitespace()
    var names: [String: String] = [:]
    if index < bytes.count && bytes[index] == 0x7D {
      index += 1
      return names
    }
    while true {
      let keyToken = try scanStringToken()
      skipWhitespace()
      try expectByte(0x3A)
      skipWhitespace()
      if keyMatches(keyToken, ascii: "info_cache") && currentByteIs(0x7B) {
        names = try parseInfoCacheObject()
      } else {
        try skipValue(depth: 2)
      }
      skipWhitespace()
      guard index < bytes.count else { throw ChromiumProfileParserError.malformedJSON }
      let next = bytes[index]
      if next == 0x2C {
        index += 1
        skipWhitespace()
        continue
      }
      if next == 0x7D {
        index += 1
        return names
      }
      throw ChromiumProfileParserError.malformedJSON
    }
  }

  private mutating func parseInfoCacheObject() throws -> [String: String] {
    index += 1  // '{'
    skipWhitespace()
    var names: [String: String] = [:]
    if index < bytes.count && bytes[index] == 0x7D {
      index += 1
      return names
    }
    while true {
      let keyToken = try scanStringToken()
      let identifier = try decodeString(keyToken)
      skipWhitespace()
      try expectByte(0x3A)
      skipWhitespace()
      if currentByteIs(0x7B) {
        if let name = try parseProfileEntryObject() {
          names[identifier] = name
        } else {
          names.removeValue(forKey: identifier)
        }
      } else {
        try skipValue(depth: 3)
        names.removeValue(forKey: identifier)
      }
      skipWhitespace()
      guard index < bytes.count else { throw ChromiumProfileParserError.malformedJSON }
      let next = bytes[index]
      if next == 0x2C {
        index += 1
        skipWhitespace()
        continue
      }
      if next == 0x7D {
        index += 1
        return names
      }
      throw ChromiumProfileParserError.malformedJSON
    }
  }

  private mutating func parseProfileEntryObject() throws -> String? {
    index += 1  // '{'
    skipWhitespace()
    var name: String?
    if index < bytes.count && bytes[index] == 0x7D {
      index += 1
      return nil
    }
    while true {
      let keyToken = try scanStringToken()
      skipWhitespace()
      try expectByte(0x3A)
      skipWhitespace()
      if keyMatches(keyToken, ascii: "name") {
        if currentByteIs(0x22) {
          let token = try scanStringToken()
          name = try decodeString(token)
        } else {
          try skipValue(depth: 4)
          name = nil
        }
      } else {
        try skipValue(depth: 4)
      }
      skipWhitespace()
      guard index < bytes.count else { throw ChromiumProfileParserError.malformedJSON }
      let next = bytes[index]
      if next == 0x2C {
        index += 1
        skipWhitespace()
        continue
      }
      if next == 0x7D {
        index += 1
        return name
      }
      throw ChromiumProfileParserError.malformedJSON
    }
  }

  private struct StringToken {
    let start: Int
    let end: Int
    let hasEscape: Bool
  }

  private mutating func skipWhitespace() {
    while index < bytes.count {
      switch bytes[index] {
      case 0x20, 0x09, 0x0A, 0x0D:
        index += 1
      default:
        return
      }
    }
  }

  private func currentByteIs(_ expected: UInt8) -> Bool {
    index < bytes.count && bytes[index] == expected
  }

  private mutating func expectByte(_ expected: UInt8) throws {
    guard index < bytes.count && bytes[index] == expected else {
      throw ChromiumProfileParserError.malformedJSON
    }
    index += 1
  }

  private mutating func skipValue(depth: Int) throws {
    guard depth <= Self.maxDepth else { throw ChromiumProfileParserError.malformedJSON }
    guard index < bytes.count else { throw ChromiumProfileParserError.malformedJSON }
    switch bytes[index] {
    case 0x7B:  // '{'
      index += 1
      skipWhitespace()
      if index < bytes.count && bytes[index] == 0x7D {
        index += 1
        return
      }
      while true {
        _ = try scanStringToken()
        skipWhitespace()
        try expectByte(0x3A)
        skipWhitespace()
        try skipValue(depth: depth + 1)
        skipWhitespace()
        guard index < bytes.count else { throw ChromiumProfileParserError.malformedJSON }
        let next = bytes[index]
        if next == 0x2C {
          index += 1
          skipWhitespace()
          continue
        }
        if next == 0x7D {
          index += 1
          return
        }
        throw ChromiumProfileParserError.malformedJSON
      }
    case 0x5B:  // '['
      index += 1
      skipWhitespace()
      if index < bytes.count && bytes[index] == 0x5D {
        index += 1
        return
      }
      while true {
        try skipValue(depth: depth + 1)
        skipWhitespace()
        guard index < bytes.count else { throw ChromiumProfileParserError.malformedJSON }
        let next = bytes[index]
        if next == 0x2C {
          index += 1
          skipWhitespace()
          continue
        }
        if next == 0x5D {
          index += 1
          return
        }
        throw ChromiumProfileParserError.malformedJSON
      }
    case 0x22:  // '"'
      _ = try scanStringToken()
    case 0x74:  // 't' -> true
      guard index + 4 <= bytes.count,
        bytes[index + 1] == 0x72,
        bytes[index + 2] == 0x75,
        bytes[index + 3] == 0x65
      else { throw ChromiumProfileParserError.malformedJSON }
      index += 4
    case 0x66:  // 'f' -> false
      guard index + 5 <= bytes.count,
        bytes[index + 1] == 0x61,
        bytes[index + 2] == 0x6C,
        bytes[index + 3] == 0x73,
        bytes[index + 4] == 0x65
      else { throw ChromiumProfileParserError.malformedJSON }
      index += 5
    case 0x6E:  // 'n' -> null
      guard index + 4 <= bytes.count,
        bytes[index + 1] == 0x75,
        bytes[index + 2] == 0x6C,
        bytes[index + 3] == 0x6C
      else { throw ChromiumProfileParserError.malformedJSON }
      index += 4
    case 0x2D, 0x30...0x39:  // number
      try skipNumber()
    default:
      throw ChromiumProfileParserError.malformedJSON
    }
  }

  private mutating func skipNumber() throws {
    if bytes[index] == 0x2D {  // '-'
      index += 1
      guard index < bytes.count else { throw ChromiumProfileParserError.malformedJSON }
    }
    if bytes[index] == 0x30 {  // '0'
      index += 1
    } else if bytes[index] >= 0x31 && bytes[index] <= 0x39 {  // '1'...'9'
      index += 1
      while index < bytes.count && bytes[index] >= 0x30 && bytes[index] <= 0x39 {
        index += 1
      }
    } else {
      throw ChromiumProfileParserError.malformedJSON
    }
    if index < bytes.count && bytes[index] == 0x2E {  // '.'
      index += 1
      guard index < bytes.count && bytes[index] >= 0x30 && bytes[index] <= 0x39 else {
        throw ChromiumProfileParserError.malformedJSON
      }
      while index < bytes.count && bytes[index] >= 0x30 && bytes[index] <= 0x39 {
        index += 1
      }
    }
    if index < bytes.count && (bytes[index] == 0x65 || bytes[index] == 0x45) {  // 'e' / 'E'
      index += 1
      if index < bytes.count && (bytes[index] == 0x2B || bytes[index] == 0x2D) {
        index += 1
      }
      guard index < bytes.count && bytes[index] >= 0x30 && bytes[index] <= 0x39 else {
        throw ChromiumProfileParserError.malformedJSON
      }
      while index < bytes.count && bytes[index] >= 0x30 && bytes[index] <= 0x39 {
        index += 1
      }
    }
  }

  private mutating func scanStringToken() throws -> StringToken {
    try expectByte(0x22)  // '"'
    let start = index
    var hasEscape = false
    while index < bytes.count {
      if let base = bytes.baseAddress {
        let rawBase = UnsafeRawPointer(base)
        let high: UInt64 = 0x8080_8080_8080_8080
        let ones: UInt64 = 0x0101_0101_0101_0101
        while index + 8 <= bytes.count {
          let w = rawBase.loadUnaligned(fromByteOffset: index, as: UInt64.self)
          let q = w ^ 0x2222_2222_2222_2222
          let s = w ^ 0x5C5C_5C5C_5C5C_5C5C
          let unsafe =
            (w | (w &- 0x2020_2020_2020_2020) | ((q &- ones) & ~q) | ((s &- ones) & ~s)) & high
          if unsafe == 0 {
            index += 8
            continue
          }
          break
        }
        guard index < bytes.count else { break }
      }
      let byte = bytes[index]
      if byte < 0x80 {
        if byte == 0x22 {  // '"'
          let end = index
          index += 1
          return StringToken(start: start, end: end, hasEscape: hasEscape)
        }
        if byte == 0x5C {  // '\'
          hasEscape = true
          index += 1
          guard index < bytes.count else { throw ChromiumProfileParserError.malformedJSON }
          let esc = bytes[index]
          switch esc {
          case 0x22, 0x5C, 0x2F, 0x62, 0x66, 0x6E, 0x72, 0x74:
            index += 1
          case 0x75:  // 'u'
            index += 1
            guard index + 4 <= bytes.count else { throw ChromiumProfileParserError.malformedJSON }
            let codeUnit = try parseHex4(at: index)
            index += 4
            if (0xDC00...0xDFFF).contains(codeUnit) {
              throw ChromiumProfileParserError.malformedJSON
            }
            if (0xD800...0xDBFF).contains(codeUnit) {
              guard index + 6 <= bytes.count, bytes[index] == 0x5C, bytes[index + 1] == 0x75 else {
                throw ChromiumProfileParserError.malformedJSON
              }
              let low = try parseHex4(at: index + 2)
              guard (0xDC00...0xDFFF).contains(low) else {
                throw ChromiumProfileParserError.malformedJSON
              }
              index += 6
            }
          default:
            throw ChromiumProfileParserError.malformedJSON
          }
          continue
        }
        if byte < 0x20 { throw ChromiumProfileParserError.malformedJSON }
        index += 1
      } else {
        try advanceUTF8Sequence()
      }
    }
    throw ChromiumProfileParserError.malformedJSON
  }

  private mutating func advanceUTF8Sequence() throws {
    let b0 = bytes[index]
    if b0 >= 0xC2 && b0 <= 0xDF {
      guard index + 1 < bytes.count, Self.isContinuation(bytes[index + 1]) else {
        throw ChromiumProfileParserError.malformedJSON
      }
      index += 2
    } else if b0 == 0xE0 {
      guard index + 2 < bytes.count,
        (0xA0...0xBF).contains(bytes[index + 1]),
        Self.isContinuation(bytes[index + 2])
      else { throw ChromiumProfileParserError.malformedJSON }
      index += 3
    } else if (0xE1...0xEC).contains(b0) || (0xEE...0xEF).contains(b0) {
      guard index + 2 < bytes.count,
        Self.isContinuation(bytes[index + 1]),
        Self.isContinuation(bytes[index + 2])
      else { throw ChromiumProfileParserError.malformedJSON }
      index += 3
    } else if b0 == 0xED {
      guard index + 2 < bytes.count,
        (0x80...0x9F).contains(bytes[index + 1]),
        Self.isContinuation(bytes[index + 2])
      else { throw ChromiumProfileParserError.malformedJSON }
      index += 3
    } else if b0 == 0xF0 {
      guard index + 3 < bytes.count,
        (0x90...0xBF).contains(bytes[index + 1]),
        Self.isContinuation(bytes[index + 2]),
        Self.isContinuation(bytes[index + 3])
      else { throw ChromiumProfileParserError.malformedJSON }
      index += 4
    } else if (0xF1...0xF3).contains(b0) {
      guard index + 3 < bytes.count,
        Self.isContinuation(bytes[index + 1]),
        Self.isContinuation(bytes[index + 2]),
        Self.isContinuation(bytes[index + 3])
      else { throw ChromiumProfileParserError.malformedJSON }
      index += 4
    } else if b0 == 0xF4 {
      guard index + 3 < bytes.count,
        (0x80...0x8F).contains(bytes[index + 1]),
        Self.isContinuation(bytes[index + 2]),
        Self.isContinuation(bytes[index + 3])
      else { throw ChromiumProfileParserError.malformedJSON }
      index += 4
    } else {
      throw ChromiumProfileParserError.malformedJSON
    }
  }

  private func keyMatches(_ token: StringToken, ascii expected: StaticString) -> Bool {
    if !token.hasEscape {
      let len = token.end - token.start
      guard len == expected.utf8CodeUnitCount else { return false }
      return expected.withUTF8Buffer { exp in
        for offset in 0..<len where bytes[token.start + offset] != exp[offset] {
          return false
        }
        return true
      }
    }
    guard let decoded = try? decodeString(token) else { return false }
    return expected.withUTF8Buffer { exp in
      decoded.utf8.elementsEqual(exp)
    }
  }

  private func decodeString(_ token: StringToken) throws -> String {
    let slice = UnsafeBufferPointer(
      start: bytes.baseAddress?.advanced(by: token.start),
      count: token.end - token.start
    )
    if !token.hasEscape {
      guard let string = String(bytes: slice, encoding: .utf8) else {
        throw ChromiumProfileParserError.malformedJSON
      }
      return string
    }

    var output: [UInt8] = []
    output.reserveCapacity(token.end - token.start)
    var i = token.start
    while i < token.end {
      let byte = bytes[i]
      if byte != 0x5C {
        output.append(byte)
        i += 1
        continue
      }
      i += 1
      let esc = bytes[i]
      i += 1
      switch esc {
      case 0x22: output.append(0x22)
      case 0x5C: output.append(0x5C)
      case 0x2F: output.append(0x2F)
      case 0x62: output.append(0x08)
      case 0x66: output.append(0x0C)
      case 0x6E: output.append(0x0A)
      case 0x72: output.append(0x0D)
      case 0x74: output.append(0x09)
      case 0x75:
        let codeUnit = try parseHex4(at: i)
        i += 4
        if (0xD800...0xDBFF).contains(codeUnit) {
          guard i + 6 <= token.end, bytes[i] == 0x5C, bytes[i + 1] == 0x75 else {
            throw ChromiumProfileParserError.malformedJSON
          }
          let low = try parseHex4(at: i + 2)
          guard (0xDC00...0xDFFF).contains(low) else {
            throw ChromiumProfileParserError.malformedJSON
          }
          i += 6
          let scalarValue = 0x10000 + ((UInt32(codeUnit) - 0xD800) << 10) + (UInt32(low) - 0xDC00)
          guard let scalar = Unicode.Scalar(scalarValue) else {
            throw ChromiumProfileParserError.malformedJSON
          }
          output.append(contentsOf: scalar.utf8)
        } else {
          guard let scalar = Unicode.Scalar(codeUnit) else {
            throw ChromiumProfileParserError.malformedJSON
          }
          output.append(contentsOf: scalar.utf8)
        }
      default:
        throw ChromiumProfileParserError.malformedJSON
      }
    }
    guard let string = String(bytes: output, encoding: .utf8) else {
      throw ChromiumProfileParserError.malformedJSON
    }
    return string
  }

  private func parseHex4(at offset: Int) throws -> UInt16 {
    var value: UInt16 = 0
    for k in 0..<4 {
      guard let digit = Self.hexValue(bytes[offset + k]) else {
        throw ChromiumProfileParserError.malformedJSON
      }
      value = (value << 4) | UInt16(digit)
    }
    return value
  }

  private static func isContinuation(_ byte: UInt8) -> Bool {
    (byte & 0xC0) == 0x80
  }

  private static func hexValue(_ byte: UInt8) -> UInt8? {
    switch byte {
    case 0x30...0x39: byte - 0x30
    case 0x41...0x46: byte - 0x41 + 10
    case 0x61...0x66: byte - 0x61 + 10
    default: nil
    }
  }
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

  private static let lowercaseHexDigits: [UInt8] = Array("0123456789abcdef".utf8)

  public static func isOpaqueIdentifier(_ value: String) -> Bool {
    guard value.hasPrefix(prefix) else { return false }
    let digest = value.utf8.dropFirst(prefix.count)
    return digest.count == SHA256.byteCount * 2
      && digest.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
  }

  static func identifier(forNormalizedPath path: String) -> String {
    let digest = SHA256.hash(data: Data(path.utf8))
    var hex = [UInt8](repeating: 0, count: SHA256.byteCount * 2)
    for (index, byte) in digest.enumerated() {
      hex[index * 2] = lowercaseHexDigits[Int(byte >> 4)]
      hex[index * 2 + 1] = lowercaseHexDigits[Int(byte & 0x0F)]
    }
    return prefix + String(decoding: hex, as: UTF8.self)
  }
}
