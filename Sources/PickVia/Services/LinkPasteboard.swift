import AppKit
import PickViaCore

@MainActor
enum LinkPasteboard {
  static func invocations(in pasteboard: NSPasteboard) -> [RouteInvocation]? {
    guard let items = pasteboard.pasteboardItems, !items.isEmpty, items.count <= 64 else { return nil }
    var result: [RouteInvocation] = []
    for item in items {
      guard !item.types.contains(.fileURL),
        let text = item.string(forType: item.types.contains(.URL) ? .URL : .string),
        let links = invocations(in: text)
      else { continue }
      let remaining = 64 - result.count
      guard remaining > 0 else { break }
      result.append(contentsOf: links.prefix(remaining))
    }
    return result.isEmpty ? nil : result
  }

  static func invocations(in text: String) -> [RouteInvocation]? {
    guard text.utf8.count <= 512 * 1024 else { return nil }
    let values = text.split(whereSeparator: \.isNewline).compactMap { line -> String? in
      let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
      return value.isEmpty ? nil : value
    }
    var parsed: [RouteInvocation] = []
    for value in values {
      if let request = invocation(value) {
        parsed.append(request)
        if parsed.count == 64 { break }
      }
    }
    return parsed.isEmpty ? nil : parsed
  }

  private static func invocation(_ text: String) -> RouteInvocation? {
    guard text.utf8.count <= 16_384,
      let url = parse(text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
      let request = try? RouteInvocation(url: url) else { return nil }
    return request
  }

  private static func parse(_ text: String) -> URL? {
    let whitespaceOrControl = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
    guard !text.unicodeScalars.contains(where: whitespaceOrControl.contains) else { return nil }
    if let exact = URL(string: text, encodingInvalidCharacters: false) { return exact }

    // Allow native Unicode domains and paths without repairing malformed ASCII or escapes.
    let bytes = Array(text.utf8)
    guard bytes.contains(where: { $0 >= 128 }) else { return nil }
    let urlASCII = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~:/?#[]@!$&'()*+,;=%".utf8)
    let hex = Set("0123456789ABCDEFabcdef".utf8)
    let digits = Array("0123456789ABCDEF".utf8)
    var encoded: [UInt8] = []
    for (index, byte) in bytes.enumerated() {
      if byte >= 128 {
        encoded.append(contentsOf: [37, digits[Int(byte >> 4)], digits[Int(byte & 15)]])
        continue
      }
      guard urlASCII.contains(byte) else { return nil }
      if byte == 37 {
        guard index + 2 < bytes.count, hex.contains(bytes[index + 1]), hex.contains(bytes[index + 2]) else { return nil }
      }
      encoded.append(byte)
    }
    let escaped = String(decoding: encoded, as: UTF8.self)
    guard let components = URLComponents(string: escaped, encodingInvalidCharacters: false) else { return nil }
    if let host = components.host, host.utf8.contains(where: { $0 >= 128 }) {
      // Only the host uses Foundation's IDNA normalization. Other components keep their existing escapes.
      var hostOnly = URLComponents()
      hostOnly.host = host
      guard hostOnly.string != nil, let normalized = hostOnly.encodedHost, !normalized.contains("%"),
        components.string == escaped, let range = components.rangeOfHost else { return nil }
      var normalizedURL = escaped
      normalizedURL.replaceSubrange(range, with: normalized)
      return URL(string: normalizedURL, encodingInvalidCharacters: false)
    }
    return URL(string: escaped, encodingInvalidCharacters: false)
  }
}
