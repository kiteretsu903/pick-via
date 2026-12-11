import Foundation

public enum RoutingModifier: String, CaseIterable, Codable, Sendable {
  case command, option, shift, control, function
}

public struct RoutingContext: Equatable, Sendable {
  public var sourceBundleIdentifier: String?
  public var modifiers: Set<RoutingModifier>?

  public init(sourceBundleIdentifier: String? = nil, modifiers: Set<RoutingModifier>? = nil) {
    self.sourceBundleIdentifier = sourceBundleIdentifier
    self.modifiers = modifiers
  }
}

public enum RoutingCondition: Codable, Equatable, Sendable {
  case host(String, includeSubdomains: Bool)
  case path(String)
  case sourceApp(String)
  case sourceApps([String])
  case modifiers(Set<RoutingModifier>)

  public static let maximumSourceApplications = 32

  public static func acceptsSourceApplicationIdentifier(_ value: String) -> Bool {
    !value.isEmpty && value.utf8.count <= 256 && value.utf8.allSatisfy {
      switch $0 {
      case 45, 46, 48...57, 65...90, 97...122: true
      default: false
      }
    }
  }

  public var isValid: Bool {
    switch self {
    case .host(let value, _): Self.normalizedHost(value) != nil
    case .path(let value): !value.isEmpty && value.utf8.count <= 256 && value.hasPrefix("/")
    case .sourceApp(let value): Self.acceptsSourceApplicationIdentifier(value)
    case .sourceApps(let values):
      (2...Self.maximumSourceApplications).contains(values.count)
        && Set(values).count == values.count
        && values.allSatisfy(Self.acceptsSourceApplicationIdentifier)
    case .modifiers: true
    }
  }

  fileprivate func matches(_ request: RoutingRequest) -> Bool {
    switch self {
    case .host:
      guard let host = request.url.host(percentEncoded: false) else { return false }
      return matchesHost(host)
    case .path(let pattern):
      guard request.kind == .web,
        let path = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.percentEncodedPath
      else { return false }
      return Self.matchesGlob(pattern, path, path: true)
    case .sourceApp(let value): return request.context.sourceBundleIdentifier == value
    case .sourceApps(let values): return request.context.sourceBundleIdentifier.map(values.contains) ?? false
    case .modifiers(let values): return request.context.modifiers == values
    }
  }

  fileprivate func matchesHost(_ value: String) -> Bool {
    guard case .host(let pattern, let includesSubdomains) = self,
      let host = Self.normalizedHost(value), let expected = Self.normalizedHost(pattern)
    else { return false }
    return host == expected || (includesSubdomains && host.hasSuffix("." + expected))
  }

  fileprivate var mismatch: RoutingRuleRejection.Reason {
    switch self {
    case .host: .domain
    case .path: .path
    case .sourceApp, .sourceApps: .sourceApp
    case .modifiers: .modifiers
    }
  }
  static func normalizedHost(_ input: String) -> String? {
    guard input.utf8.count <= 254, !input.isEmpty else { return nil }
    let value = input.hasSuffix(".") ? String(input.dropLast()) : input
    let labels = value.split(separator: ".", omittingEmptySubsequences: false)
    guard
      labels.allSatisfy({ label in
        !label.isEmpty && !label.hasPrefix("-") && !label.hasSuffix("-")
          && label.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "-"
          }
      })
    else { return nil }
    var components = URLComponents()
    components.scheme = "https"
    components.host = value
    return components.url?.host(percentEncoded: false)?.lowercased()
  }

  /// A mail domain rule matches every recognized recipient. Mixed domains or
  /// malformed addresses do not select a rule for one particular account.
  public static func mailRecipientDomains(in url: URL) -> [String]? {
    guard url.scheme?.lowercased() == "mailto",
      !url.absoluteString.dropFirst("mailto:".count).hasPrefix("//"),
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return nil }
    var fields: [String] = []
    if !components.percentEncodedPath.isEmpty { fields.append(components.percentEncodedPath) }
    for field in components.percentEncodedQueryItems ?? [] {
      guard let name = field.name.removingPercentEncoding?.lowercased(),
        ["to", "cc", "bcc"].contains(name)
      else { continue }
      guard let value = field.value else { return nil }
      fields.append(value)
    }
    var domains: [String] = []
    for field in fields {
      guard let recipients = MailLinkRecipient.parse(field) else { return nil }
      let known = recipients.compactMap(\.domain)
      guard known.count == recipients.count else { return nil }
      domains += known
    }
    return domains
  }

  private static func matchesGlob(_ pattern: String, _ input: String, path: Bool) -> Bool {
    var tokens = Array(globCharacters(pattern, path: path).reversed())
    let characters = globCharacters(input, path: path)
    var matches = [Bool](repeating: false, count: characters.count + 1)
    matches[0] = true
    while let token = tokens.popLast() {
      if token == "*" {
        let recursive = tokens.last == "*"
        if recursive { tokens.removeLast() }
        if path && recursive && tokens.last == "/" {
          tokens.removeLast()
          var earlierMatch = matches[0]
          for (offset, character) in characters.enumerated() {
            let index = offset + 1
            let previousMatch = matches[index]
            matches[index] = previousMatch || (earlierMatch && character == "/")
            earlierMatch = earlierMatch || previousMatch
          }
          continue
        }
        let crossesSlash = !path || recursive
        for (offset, character) in characters.enumerated() {
          let index = offset + 1
          if crossesSlash || character != "/" {
            matches[index] = matches[index] || matches[index - 1]
          }
        }
      } else {
        for index in characters.indices.reversed() {
          matches[index + 1] = matches[index] && characters[index] == token
        }
        matches[0] = false
      }
    }
    return matches[characters.count]
  }

  // A leading combining mark in a filename can join the previous slash into
  // one Character. Split on the scalar so the glob always sees the separator.
  private static func globCharacters(_ text: String, path: Bool) -> [Character] {
    guard path else { return Array(text) }
    var result: [Character] = []
    for (index, component) in text.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).enumerated() {
      if index != 0 { result.append("/") }
      result.append(contentsOf: String(component))
    }
    return result
  }

}

public enum RoutingAction: Codable, Equatable, Sendable {
  case ask
  case open(RouteTarget.ID)
}

public struct RoutingRule: Identifiable, Codable, Equatable, Sendable {
  public var id: UUID
  public var name: String
  public var isEnabled: Bool
  public var conditions: [RoutingCondition]
  public var action: RoutingAction

  public init(id: UUID = UUID(), name: String, isEnabled: Bool = true,
    conditions: [RoutingCondition] = [], action: RoutingAction = .ask) {
    self.id = id
    self.name = name
    self.isEnabled = isEnabled
    self.conditions = conditions
    self.action = action
  }

  public static func domainDraft(url: URL, target: RouteTarget.ID) -> RoutingRule? {
    guard (try? URLValidator.validate(url).kind) == .web,
      let rawHost = url.host(percentEncoded: false), let host = RoutingCondition.normalizedHost(rawHost)
    else { return nil }
    return RoutingRule(name: host, conditions: [.host(host, includeSubdomains: false)], action: .open(target))
  }

  public static func pickerDomainDraft(for request: RoutingRequest, target: RouteTarget.ID) -> RoutingRule? {
    guard !request.isPreview else { return nil }
    switch request.kind {
    case .web: return domainDraft(url: request.url, target: target)
    case .mail:
      guard let domains = RoutingCondition.mailRecipientDomains(in: request.url), let host = domains.first,
        domains.allSatisfy({ $0 == host }) else { return nil }
      return RoutingRule(name: host, conditions: [.host(host, includeSubdomains: false)], action: .open(target))
    case .file: return nil
    }
  }
}

public struct RoutingPolicy: Codable, Equatable, Sendable {
  public var usualAction: RoutingAction
  public var rules: [RoutingRule]

  public init(usualAction: RoutingAction = .ask, rules: [RoutingRule] = []) {
    self.usualAction = usualAction
    self.rules = rules
  }

  public func validate() throws {
    guard rules.count <= 250, Set(rules.map(\.id)).count == rules.count,
      rules.allSatisfy({ rule in
        !rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          && rule.name.utf8.count <= 256 && rule.conditions.count <= 32
          && rule.conditions.allSatisfy(\.isValid)
      }) else { throw RoutingPolicyError.invalidRule }
  }
}

public enum RoutingPolicyError: Error, Equatable, Sendable {
  case invalidFileHandler, invalidWebmailDestination, invalidRule, invalidPickerStyle, invalidPickerOrder, couldNotLoad
}

public struct RoutingRuleRejection: Equatable, Identifiable, Sendable {
  public enum Reason: Equatable, Sendable { case disabled, domain, path, sourceApp, sourceUnknown, modifiers, modifiersUnknown }
  public let id: RoutingRule.ID
  public let name: String
  public let reason: Reason
}

public struct RoutingDecision: Equatable, Sendable {
  public enum Outcome: Equatable, Sendable { case choose, open(RouteTarget.ID) }
  public enum Explanation: Equatable, Sendable {
    case configuredAction, targetUnavailable, noEligibleTargets, userRequestedChooser
    case webmailCannotCompose(WebmailComposeError)
  }
  public struct Trace: Equatable, Sendable {
    public enum ExceptionEvaluation: String, Codable, Sendable { case checked, skipped }
    public let explanation: Explanation
    public let exceptionName: String?
    public let exceptionEvaluation: ExceptionEvaluation
  }
  public let matchedRuleName: String?
  public let matchedRuleID: RoutingRule.ID?
  public let snapshot: RoutingTargetSnapshot
  public let outcome: Outcome
  public let explanation: Explanation
  public let earlierExceptions: [RoutingRuleRejection]
  public let request: RoutingRequest

  public var trace: Trace {
    Trace(explanation: explanation, exceptionName: matchedRuleName,
      exceptionEvaluation: request.intent == .choose ? .skipped : .checked)
  }

  public func deliveryURL(for id: RouteTarget.ID) throws -> URL? {
    guard let target = snapshot.targets.first(where: { $0.id == id }) else { return nil }
    if case .webmail(let destination, _) = target.capability {
      return try destination.provider.composeURL(for: request.url)
    }
    return request.url
  }
}

public enum RoutingPolicyEvaluator {
  public static func decide(_ request: RoutingRequest, policy: RoutingPolicy,
    available: RoutingTargetSnapshot) -> RoutingDecision {
    let snapshot = available.eligible(for: request)
    var rejected: [RoutingRuleRejection] = []
    let rule = request.intent == .choose || request.kind == .file ? nil : policy.rules.first { rule in
      if let reason = rejection(of: rule, request: request) {
        rejected.append(RoutingRuleRejection(id: rule.id, name: rule.name, reason: reason))
        return false
      }
      return true
    }
    let action = request.intent == .choose ? RoutingAction.ask : rule?.action ?? policy.usualAction
    func decision(_ outcome: RoutingDecision.Outcome, _ explanation: RoutingDecision.Explanation) -> RoutingDecision {
      RoutingDecision(matchedRuleName: rule?.name, matchedRuleID: rule?.id, snapshot: snapshot,
        outcome: outcome, explanation: explanation, earlierExceptions: rejected, request: request)
    }
    guard !snapshot.targets.isEmpty else { return decision(.choose, .noEligibleTargets) }
    switch action {
    case .ask: return decision(.choose, request.intent == .choose ? .userRequestedChooser : .configuredAction)
    case .open(let id):
      guard let target = snapshot.targets.first(where: { $0.id == id }) else { return decision(.choose, .targetUnavailable) }
      if case .webmail(let destination, _) = target.capability {
        do { _ = try destination.provider.composeURL(for: request.url) }
        catch { return decision(.choose, .webmailCannotCompose(error as? WebmailComposeError ?? .invalidMailLink)) }
      }
      return decision(.open(id), .configuredAction)
    }
  }

  private static func rejection(of rule: RoutingRule, request: RoutingRequest) -> RoutingRuleRejection.Reason? {
    guard rule.isEnabled else { return .disabled }
    let domains = rule.conditions.filter { if case .host = $0 { return true }; return false }
    if !domains.isEmpty {
      if request.kind == .mail {
        guard let recipients = RoutingCondition.mailRecipientDomains(in: request.url), !recipients.isEmpty,
          recipients.allSatisfy({ domain in domains.contains { $0.matchesHost(domain) } }) else { return .domain }
      } else if !domains.contains(where: { $0.matches(request) }) { return .domain }
    }
    for condition in rule.conditions {
      if case .host = condition { continue }
      guard condition.matches(request) else {
        if case .sourceApp = condition, request.context.sourceBundleIdentifier == nil { return .sourceUnknown }
        if case .sourceApps = condition, request.context.sourceBundleIdentifier == nil { return .sourceUnknown }
        if case .modifiers = condition, request.context.modifiers == nil { return .modifiersUnknown }
        return condition.mismatch
      }
    }
    return nil
  }
}
