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

  fileprivate var mismatch: RoutingRuleRejection.Reason {
    switch self {
    case .host: .domain
    case .path: .path
    case .sourceApp, .sourceApps: .sourceApp
    case .modifiers: .modifiers
    }
  }

  static func normalizedHost(_ input: String) -> String? {
    let utf8Count = input.utf8.count
    guard utf8Count <= 254, utf8Count > 0 else { return nil }
    var isASCII = true
    for byte in input.utf8 where byte >= 0x80 {
      isASCII = false
      break
    }
    if isASCII {
      return normalizedASCIIHost(input)
    }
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

  private static func normalizedASCIIHost(_ input: String) -> String? {
    var copy = input
    return copy.withUTF8 { bytes -> String? in
      let effectiveCount = bytes.last == 0x2E ? bytes.count - 1 : bytes.count
      guard validateASCIIHostPrefix(bytes, count: effectiveCount) else { return nil }
      var needsLowercase = false
      for i in 0..<effectiveCount where bytes[i] >= 0x41 && bytes[i] <= 0x5A {
        needsLowercase = true
        break
      }
      if !needsLowercase && effectiveCount == bytes.count {
        return input
      }
      let lowercased = [UInt8](unsafeUninitializedCapacity: effectiveCount) { buffer, initializedCount in
        for i in 0..<effectiveCount {
          let b = bytes[i]
          buffer[i] = (b >= 0x41 && b <= 0x5A) ? b + 32 : b
        }
        initializedCount = effectiveCount
      }
      return String(decoding: lowercased, as: UTF8.self)
    }
  }

  fileprivate static func normalizedHostMatches(
    pattern: String,
    normalizedTarget: String,
    includeSubdomains: Bool
  ) -> Bool {
    let patternCount = pattern.utf8.count
    guard patternCount > 0, patternCount <= 254 else { return false }

    var p = pattern
    var t = normalizedTarget
    let asciiMatched: Bool? = p.withUTF8 { pBuf in
      t.withUTF8 { tBuf in
        for i in 0..<pBuf.count where pBuf[i] >= 0x80 { return nil }
        for i in 0..<tBuf.count where tBuf[i] >= 0x80 { return nil }
        let effLen = pBuf[pBuf.count - 1] == 0x2E ? pBuf.count - 1 : pBuf.count
        guard validateASCIIHostPrefix(pBuf, count: effLen) else { return false }
        let tLen = tBuf.count
        if tLen == effLen {
          for i in 0..<effLen {
            let pb = pBuf[i]
            let lower = (pb >= 0x41 && pb <= 0x5A) ? pb + 32 : pb
            if lower != tBuf[i] { return false }
          }
          return true
        }
        guard includeSubdomains, tLen > effLen else { return false }
        let offset = tLen - effLen
        guard tBuf[offset - 1] == 0x2E else { return false }
        for i in 0..<effLen {
          let pb = pBuf[i]
          let lower = (pb >= 0x41 && pb <= 0x5A) ? pb + 32 : pb
          if lower != tBuf[offset + i] { return false }
        }
        return true
      }
    }
    if let asciiMatched { return asciiMatched }

    guard let expected = normalizedHost(pattern) else { return false }
    return normalizedTarget == expected
      || (includeSubdomains && normalizedTarget.hasSuffix("." + expected))
  }

  private static func validateASCIIHostPrefix(
    _ bytes: UnsafeBufferPointer<UInt8>,
    count: Int
  ) -> Bool {
    guard count > 0 else { return false }
    var labelLen = 0
    var lastByte: UInt8 = 0
    for i in 0..<count {
      let b = bytes[i]
      if b == 0x2E {
        if labelLen == 0 || lastByte == 0x2D { return false }
        labelLen = 0
      } else if b == 0x2D {
        if labelLen == 0 { return false }
        labelLen += 1
      } else if (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) {
        labelLen += 1
      } else {
        return false
      }
      lastByte = b
    }
    return labelLen > 0 && lastByte != 0x2D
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

  fileprivate static func matchesGlob(_ pattern: String, _ input: String, path: Bool) -> Bool {
    let asciiResult: Bool? = pattern.utf8.withContiguousStorageIfAvailable { pBuf in
      input.utf8.withContiguousStorageIfAvailable { sBuf in
        for i in 0..<pBuf.count where pBuf[i] >= 0x80 { return nil }
        for i in 0..<sBuf.count where sBuf[i] >= 0x80 { return nil }
        return matchesASCIIGlob(pattern: pBuf, input: sBuf, path: path)
      } ?? nil
    } ?? nil
    if let asciiResult { return asciiResult }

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

  private static func matchesASCIIGlob(
    pattern pBuf: UnsafeBufferPointer<UInt8>,
    input sBuf: UnsafeBufferPointer<UInt8>,
    path: Bool
  ) -> Bool {
    let pn = pBuf.count
    let sn = sBuf.count
    return withUnsafeTemporaryAllocation(of: Bool.self, capacity: sn + 1) { matches in
      matches.initialize(repeating: false)
      defer { matches.deinitialize() }
      matches[0] = true
      var pi = 0
      while pi < pn {
        let token = pBuf[pi]
        pi += 1
        if token == 0x2A {  // '*'
          let recursive = pi < pn && pBuf[pi] == 0x2A
          if recursive { pi += 1 }
          if path && recursive && pi < pn && pBuf[pi] == 0x2F {  // '/'
            pi += 1
            var earlierMatch = matches[0]
            for offset in 0..<sn {
              let idx = offset + 1
              let previousMatch = matches[idx]
              matches[idx] = previousMatch || (earlierMatch && sBuf[offset] == 0x2F)
              earlierMatch = earlierMatch || previousMatch
            }
            continue
          }
          let crossesSlash = !path || recursive
          for offset in 0..<sn {
            let idx = offset + 1
            if crossesSlash || sBuf[offset] != 0x2F {
              matches[idx] = matches[idx] || matches[idx - 1]
            }
          }
        } else {
          for idx in stride(from: sn - 1, through: 0, by: -1) {
            matches[idx + 1] = matches[idx] && sBuf[idx] == token
          }
          matches[0] = false
        }
      }
      return matches[sn]
    }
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
  public var pickerModifiers: Set<RoutingModifier>?

  public init(
    usualAction: RoutingAction = .ask,
    rules: [RoutingRule] = [],
    pickerModifiers: Set<RoutingModifier>? = nil
  ) {
    self.usualAction = usualAction
    self.rules = rules
    self.pickerModifiers = pickerModifiers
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
    var context = EvaluatedRequestContext(request: request)
    let rule: RoutingRule?
    if request.intent == .choose || request.kind == .file {
      rule = nil
    } else {
      if !policy.rules.isEmpty {
        rejected.reserveCapacity(policy.rules.count)
      }
      var matchedRule: RoutingRule?
      for candidate in policy.rules {
        if let reason = rejection(of: candidate, request: request, context: &context) {
          rejected.append(RoutingRuleRejection(id: candidate.id, name: candidate.name, reason: reason))
        } else {
          matchedRule = candidate
          break
        }
      }
      rule = matchedRule
    }
    let modifierForcedChooser: Bool = {
      guard request.kind == .file, request.intent != .choose,
        case .open = policy.usualAction,
        let trigger = policy.pickerModifiers, !trigger.isEmpty,
        let held = request.context.modifiers
      else { return false }
      return held == trigger
    }()
    let action = (request.intent == .choose || modifierForcedChooser)
      ? RoutingAction.ask
      : rule?.action ?? policy.usualAction
    func decision(_ outcome: RoutingDecision.Outcome, _ explanation: RoutingDecision.Explanation) -> RoutingDecision {
      RoutingDecision(matchedRuleName: rule?.name, matchedRuleID: rule?.id, snapshot: snapshot,
        outcome: outcome, explanation: explanation, earlierExceptions: rejected, request: request)
    }
    guard !snapshot.targets.isEmpty else { return decision(.choose, .noEligibleTargets) }
    switch action {
    case .ask:
      return decision(
        .choose,
        (request.intent == .choose || modifierForcedChooser) ? .userRequestedChooser : .configuredAction
      )
    case .open(let id):
      guard let target = snapshot.targets.first(where: { $0.id == id }) else { return decision(.choose, .targetUnavailable) }
      if case .webmail(let destination, _) = target.capability {
        do { _ = try destination.provider.composeURL(for: request.url) }
        catch { return decision(.choose, .webmailCannotCompose(error as? WebmailComposeError ?? .invalidMailLink)) }
      }
      return decision(.open(id), .configuredAction)
    }
  }

  private struct EvaluatedRequestContext {
    let request: RoutingRequest
    private var resolvedWebHost: String??
    private var resolvedWebPath: String??
    private var resolvedMailDomains: [String]??

    init(request: RoutingRequest) {
      self.request = request
    }

    mutating func webHost() -> String? {
      if let cached = resolvedWebHost { return cached }
      let computed = request.url.host(percentEncoded: false).flatMap(RoutingCondition.normalizedHost)
      resolvedWebHost = .some(computed)
      return computed
    }

    mutating func webPath() -> String? {
      if let cached = resolvedWebPath { return cached }
      let computed: String? = request.kind == .web
        ? URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.percentEncodedPath
        : nil
      resolvedWebPath = .some(computed)
      return computed
    }

    mutating func mailDomains() -> [String]? {
      if let cached = resolvedMailDomains { return cached }
      let computed = RoutingCondition.mailRecipientDomains(in: request.url)
      resolvedMailDomains = .some(computed)
      return computed
    }
  }

  private static func rejection(
    of rule: RoutingRule,
    request: RoutingRequest,
    context: inout EvaluatedRequestContext
  ) -> RoutingRuleRejection.Reason? {
    guard rule.isEnabled else { return .disabled }
    var hasHostCondition = false
    if request.kind == .mail {
      for condition in rule.conditions {
        if case .host = condition { hasHostCondition = true; break }
      }
      if hasHostCondition {
        guard let recipients = context.mailDomains(), !recipients.isEmpty else { return .domain }
        let allCovered = recipients.allSatisfy { domain in
          rule.conditions.contains { condition in
            guard case .host(let pattern, let includeSubdomains) = condition else { return false }
            return RoutingCondition.normalizedHostMatches(
              pattern: pattern, normalizedTarget: domain, includeSubdomains: includeSubdomains)
          }
        }
        guard allCovered else { return .domain }
      }
    } else {
      var hostMatched = false
      for condition in rule.conditions {
        guard case .host(let pattern, let includeSubdomains) = condition else { continue }
        hasHostCondition = true
        if !hostMatched, let host = context.webHost(),
          RoutingCondition.normalizedHostMatches(
            pattern: pattern, normalizedTarget: host, includeSubdomains: includeSubdomains)
        {
          hostMatched = true
        }
      }
      if hasHostCondition && !hostMatched { return .domain }
    }

    for condition in rule.conditions {
      let matched: Bool
      switch condition {
      case .host: continue
      case .path(let pattern):
        guard let path = context.webPath() else { return .path }
        matched = RoutingCondition.matchesGlob(pattern, path, path: true)
      case .sourceApp(let value):
        matched = request.context.sourceBundleIdentifier == value
      case .sourceApps(let values):
        matched = request.context.sourceBundleIdentifier.map(values.contains) ?? false
      case .modifiers(let values):
        matched = request.context.modifiers == values
      }
      if !matched {
        if case .sourceApp = condition, request.context.sourceBundleIdentifier == nil { return .sourceUnknown }
        if case .sourceApps = condition, request.context.sourceBundleIdentifier == nil { return .sourceUnknown }
        if case .modifiers = condition, request.context.modifiers == nil { return .modifiersUnknown }
        return condition.mismatch
      }
    }
    return nil
  }
}
