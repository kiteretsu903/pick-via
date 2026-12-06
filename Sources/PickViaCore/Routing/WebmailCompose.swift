import Foundation
import Network

public enum WebmailProvider: String, CaseIterable, Codable, Identifiable, Sendable {
  case gmail
  case outlookWork
  case outlookPersonal
  case fastmail

  public var id: Self { self }

  public var name: String {
    switch self {
    case .gmail: "Gmail"
    case .outlookWork: L10n.tr("Outlook for work or school")
    case .outlookPersonal: "Outlook.com"
    case .fastmail: "Fastmail"
    }
  }

  public var endpoint: URL {
    switch self {
    case .gmail: URL(string: "https://mail.google.com/mail/")!
    case .outlookWork: URL(string: "https://outlook.office.com/mail/deeplink/compose")!
    case .outlookPersonal: URL(string: "https://outlook.live.com/mail/deeplink/compose")!
    case .fastmail: URL(string: "https://app.fastmail.com/mail/compose")!
    }
  }

  public var supportsCopies: Bool { self == .gmail || self == .fastmail }

  public func composeURL(for mailLink: URL) throws -> URL {
    try WebmailCompose(url: mailLink).url(for: self)
  }
}

public struct WebmailDestination: Codable, Equatable, Identifiable, Sendable {
  public var id: RouteTarget.ID { "webmail|\(provider.rawValue)|\(browserTargetID)" }
  public let provider: WebmailProvider
  public let browserTargetID: RouteTarget.ID
  public var isEnabled: Bool

  public init(provider: WebmailProvider, browserTargetID: RouteTarget.ID, isEnabled: Bool = true) {
    self.provider = provider
    self.browserTargetID = browserTargetID
    self.isEnabled = isEnabled
  }
}

public enum WebmailComposeError: Error, Equatable, Sendable {
  case invalidMailLink
  case unsupportedCopyRecipients

  public var userMessage: String {
    switch self {
    case .invalidMailLink: "This email link could not be converted. Choose a native mail app to open it."
    case .unsupportedCopyRecipients: "This Outlook target cannot preserve Cc and Bcc from an email link. Choose another mail target."
    }
  }
}

struct WebmailCompose: Equatable, Sendable {
  private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
  private static let bodyDisallowed = CharacterSet.controlCharacters.subtracting(CharacterSet(charactersIn: "\r\n\t"))
  private(set) var to: [String] = []
  private(set) var cc: [String] = []
  private(set) var bcc: [String] = []
  private(set) var subject: String?
  private(set) var body: String?

  init(url: URL) throws {
    guard url.scheme?.lowercased() == "mailto", let input = URLComponents(url: url, resolvingAgainstBaseURL: false),
      !url.absoluteString.dropFirst("mailto:".count).hasPrefix("//"), input.percentEncodedFragment == nil
    else { throw WebmailComposeError.invalidMailLink }
    if !input.percentEncodedPath.isEmpty { to = try Self.recipients(input.percentEncodedPath) }
    for field in input.percentEncodedQueryItems ?? [] {
      switch field.name.removingPercentEncoding?.lowercased() {
      case "to": to += try Self.recipients(field.value)
      case "cc": cc += try Self.recipients(field.value)
      case "bcc": bcc += try Self.recipients(field.value)
      case "subject":
        guard subject == nil else { throw WebmailComposeError.invalidMailLink }
        subject = try Self.field(field.value, excluding: .controlCharacters.union(.newlines))
      case "body":
        guard body == nil else { throw WebmailComposeError.invalidMailLink }
        body = try Self.field(field.value, excluding: Self.bodyDisallowed)
      default: continue
      }
    }
  }

  func url(for provider: WebmailProvider) throws -> URL {
    guard provider.supportsCopies || (cc.isEmpty && bcc.isEmpty) else {
      throw WebmailComposeError.unsupportedCopyRecipients
    }
    var items: [URLQueryItem]
    switch provider {
    case .gmail:
      items = [URLQueryItem(name: "extsrc", value: "mailto"), URLQueryItem(name: "url", value: sanitizedMailURL)]
    case .fastmail:
      items = [URLQueryItem(name: "mailto", value: sanitizedMailURL)]
    case .outlookWork, .outlookPersonal:
      items = Self.composeFields(to: to, cc: [], bcc: [], subject: subject, body: body)
    }
    var destination = URLComponents(url: provider.endpoint, resolvingAgainstBaseURL: false)!
    if !items.isEmpty { destination.percentEncodedQueryItems = items.map(Self.encodedItem) }
    guard let url = destination.url else { throw WebmailComposeError.invalidMailLink }
    return url
  }

  private var sanitizedMailURL: String {
    var address = URLComponents()
    address.scheme = "mailto"
    address.percentEncodedPath = to.map {
      Self.encode($0, allowing: Self.unreserved.union(CharacterSet(charactersIn: "@")))
    }.joined(separator: ",")
    let items = Self.composeFields(to: [], cc: cc, bcc: bcc, subject: subject, body: body)
    if !items.isEmpty { address.percentEncodedQueryItems = items.map(Self.encodedItem) }
    return address.string!
  }

  private static func composeFields(to: [String], cc: [String], bcc: [String], subject: String?, body: String?)
    -> [URLQueryItem]
  {
    var fields: [URLQueryItem] = []
    for (name, addresses) in [("to", to), ("cc", cc), ("bcc", bcc)] where !addresses.isEmpty {
      fields.append(URLQueryItem(name: name, value: addresses.joined(separator: ",")))
    }
    if let subject { fields.append(URLQueryItem(name: "subject", value: subject)) }
    if let body { fields.append(URLQueryItem(name: "body", value: body)) }
    return fields
  }

  private static func encodedItem(_ item: URLQueryItem) -> URLQueryItem {
    URLQueryItem(name: item.name, value: item.value.map { encode($0, allowing: unreserved) })
  }

  private static func encode(_ text: String, allowing allowed: CharacterSet) -> String {
    text.addingPercentEncoding(withAllowedCharacters: allowed)!
  }

  private static func field(_ encoded: String?, excluding invalid: CharacterSet) throws -> String {
    guard let decoded = encoded?.removingPercentEncoding, decoded.rangeOfCharacter(from: invalid) == nil
    else { throw WebmailComposeError.invalidMailLink }
    return decoded
  }

  private static func recipients(_ encoded: String?) throws -> [String] {
    guard let recipients = MailLinkRecipient.parse(encoded) else { throw WebmailComposeError.invalidMailLink }
    return recipients.map(\.address)
  }
}

struct MailLinkRecipient {
  let address: String
  let domain: String?

  static func parse(_ encoded: String?) -> [Self]? {
    guard let text = encoded?.removingPercentEncoding,
      text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { return nil }
    if text.isEmpty { return [] }
    var result: [Self] = []
    var start = text.startIndex
    var quoted = false
    var escaped = false
    for index in text.indices {
      let character = text[index]
      if escaped { escaped = false }
      else if quoted && character == "\\" { escaped = true }
      else if character == "\"" { quoted.toggle() }
      else if !quoted && character == "," {
        guard let recipient = mailbox(text[start..<index]) else { return nil }
        result.append(recipient)
        start = text.index(after: index)
      }
    }
    guard !quoted, !escaped, let last = mailbox(text[start...]) else { return nil }
    result.append(last)
    return result
  }

  private static func mailbox(_ text: Substring) -> Self? {
    let address = text.trimmingCharacters(in: .whitespaces)
    guard let separator = address.lastIndex(of: "@"), separator != address.startIndex else { return nil }
    let local = address[..<separator]
    let host = String(address[address.index(after: separator)...])
    let domain = RoutingCondition.normalizedHost(host)
    guard domain != nil || isAddressLiteral(host) else { return nil }
    let atomCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "!#$%&'*+-/=?^_`{|}~."))
    guard isQuotedLocalPart(local) || (local.unicodeScalars.allSatisfy(atomCharacters.contains)
      && !local.hasPrefix(".") && !local.hasSuffix(".") && !local.contains(".."))
    else { return nil }
    return Self(address: address, domain: domain)
  }

  private static func isAddressLiteral(_ host: String) -> Bool {
    guard host.first == "[", host.last == "]" else { return false }
    let address = host.dropFirst().dropLast()
    if address.lowercased().hasPrefix("ipv6:") {
      return IPv6Address(String(address.dropFirst("ipv6:".count))) != nil
    }
    return IPv4Address(String(address)) != nil
  }

  private static func isQuotedLocalPart(_ text: Substring) -> Bool {
    guard text.count >= 2, text.first == "\"", text.last == "\"" else { return false }
    var escaped = false
    for character in text.dropFirst().dropLast() {
      if escaped { escaped = false }
      else if character == "\\" { escaped = true }
      else if character == "\"" { return false }
    }
    return !escaped
  }
}
