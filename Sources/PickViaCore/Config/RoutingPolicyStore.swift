import Foundation

public struct RoutingPolicies: Codable, Equatable, Sendable {
  public var web: RoutingPolicy
  public var mail: RoutingPolicy
  public var pickerKeys: PickerKeys?
  public var pickerStyles: [RouteTarget.ID: PickerTargetStyle]?
  public var webmailDestinations: [WebmailDestination]?
  public var fileHandlers: [FileHandler]?

  public init(web: RoutingPolicy = RoutingPolicy(), mail: RoutingPolicy = RoutingPolicy()) {
    self.web = web
    self.mail = mail
  }

  public subscript(kind: RouteKind) -> RoutingPolicy {
    get { switch kind { case .web: web; case .mail: mail; case .file: RoutingPolicy() } }
    set { switch kind { case .web: web = newValue; case .mail: mail = newValue; case .file: break } }
  }

  public mutating func retainPickerCustomizations(for targetIDs: Set<RouteTarget.ID>) {
    let groups = Set((fileHandlers ?? []).map(\.id))
    retainPickerCustomizations { id in
      if let group = PickerKeys.fileGroup(of: id) { return groups.contains(group) }
      return targetIDs.contains(id)
    }
  }

  public mutating func removePickerCustomizations(forFileGroups groups: Set<FileHandler.ID>) {
    retainPickerCustomizations { id in PickerKeys.fileGroup(of: id).map { !groups.contains($0) } ?? true }
  }

  private mutating func retainPickerCustomizations(where keep: (RouteTarget.ID) -> Bool) {
    pickerKeys?.retainAssignments(where: keep)
    if pickerKeys == PickerKeys() { pickerKeys = nil }
    if let pickerStyles {
      let retained = pickerStyles.filter { keep($0.key) }
      self.pickerStyles = retained.isEmpty ? nil : retained
    }
  }

  public func validate() throws {
    try web.validate()
    try mail.validate()
    if let fileHandlers { try FileHandler.validate(fileHandlers) }
    if let webmailDestinations {
      guard Set(webmailDestinations.map(\.id)).count == webmailDestinations.count,
        webmailDestinations.allSatisfy({ !$0.browserTargetID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
      else { throw RoutingPolicyError.invalidWebmailDestination }
    }
    try pickerKeys?.validate()
    guard pickerStyles?.values.allSatisfy({ $0.name.map(PickerTargetStyle.isValidName) != false }) != false
    else { throw RoutingPolicyError.invalidPickerStyle }
  }

  public func sanitized() -> RoutingPolicies {
    var sanitized = RoutingPolicies(
      web: Self.sanitizedPolicy(web),
      mail: Self.sanitizedPolicy(mail)
    )
    if let webmailDestinations {
      var seenIDs = Set<WebmailDestination.ID>()
      var valid: [WebmailDestination] = []
      for destination in webmailDestinations {
        guard !seenIDs.contains(destination.id),
          !destination.browserTargetID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { continue }
        seenIDs.insert(destination.id)
        valid.append(destination)
      }
      sanitized.webmailDestinations = valid.isEmpty ? nil : valid
    }
    if let fileHandlers {
      let valid = Self.sanitizedFileHandlers(fileHandlers)
      sanitized.fileHandlers = valid.isEmpty ? nil : valid
    }
    if let pickerKeys {
      let validKeys = pickerKeys.sanitized()
      sanitized.pickerKeys = validKeys == PickerKeys() ? nil : validKeys
    }
    if let pickerStyles {
      let validStyles = pickerStyles.filter { $0.value.name.map(PickerTargetStyle.isValidName) != false }
      sanitized.pickerStyles = validStyles.isEmpty ? nil : validStyles
    }
    return sanitized
  }

  private static func sanitizedPolicy(_ policy: RoutingPolicy) -> RoutingPolicy {
    var seenRuleIDs = Set<RoutingRule.ID>()
    var validRules: [RoutingRule] = []
    for rule in policy.rules {
      guard validRules.count < 250,
        !seenRuleIDs.contains(rule.id),
        !rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        rule.name.utf8.count <= 256,
        rule.conditions.count <= 32,
        rule.conditions.allSatisfy(\.isValid)
      else { continue }
      seenRuleIDs.insert(rule.id)
      validRules.append(rule)
    }
    return RoutingPolicy(usualAction: policy.usualAction, rules: validRules)
  }

  private static func sanitizedFileHandlers(_ handlers: [FileHandler]) -> [FileHandler] {
    var seenHandlerIDs = Set<FileHandler.ID>()
    var claimedMatches = Set<FileMatch>()
    var validHandlers: [FileHandler] = []
    for handler in handlers {
      guard !seenHandlerIDs.contains(handler.id),
        !handler.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        handler.name.utf8.count <= 256
      else { continue }
      var matches: [FileMatch] = []
      var candidateMatches = claimedMatches
      for match in handler.matches where match.isValid && !candidateMatches.contains(match) {
        candidateMatches.insert(match)
        matches.append(match)
      }
      guard !matches.isEmpty else { continue }
      seenHandlerIDs.insert(handler.id)
      claimedMatches = candidateMatches

      var seenChoiceIDs = Set<RoutedApplication.ID>()
      var invalidChoiceIDs = Set<RoutedApplication.ID>()
      var validChoices: [FileApplicationChoice] = []
      for choice in handler.applications {
        guard !seenChoiceIDs.contains(choice.id),
          RoutingCondition.acceptsSourceApplicationIdentifier(choice.id),
          choice.applicationPath.map({ $0.hasPrefix("/") && !$0.contains("\0") }) ?? true
        else {
          invalidChoiceIDs.insert(choice.id)
          continue
        }
        seenChoiceIDs.insert(choice.id)
        validChoices.append(choice)
      }

      let droppedChoiceIDs = invalidChoiceIDs.subtracting(seenChoiceIDs)
      var usualAction = handler.policy.usualAction
      if case .open(let targetID) = usualAction,
        droppedChoiceIDs.contains(where: {
          FileCatalog.targetID(handlerID: handler.id, appID: $0) == targetID
        })
      {
        usualAction = .ask
      }

      let validOrder = handler.pickerOrder.flatMap {
        PickerApplicationOrder.isValid($0) ? $0 : nil
      }
      var sanitizedHandler = FileHandler(
        id: handler.id,
        name: handler.name,
        matches: matches,
        applications: validChoices,
        policy: RoutingPolicy(usualAction: usualAction, rules: [])
      )
      sanitizedHandler.pickerOrder = validOrder
      validHandlers.append(sanitizedHandler)
    }
    return validHandlers
  }
}

public struct PickerTargetStyle: Codable, Equatable, Sendable {
  public var name: String?
  public init(name: String? = nil) { self.name = name }

  public static func isValidName(_ name: String) -> Bool {
    !name.isEmpty && name.utf8.count <= 1024 && name.count <= 80
      && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
      && name.unicodeScalars.allSatisfy {
        $0.properties.generalCategory != .control && !CharacterSet.newlines.contains($0)
      }
  }
}

public struct PickerKeys: Codable, Equatable, Sendable {
  public enum AssignmentError: Error, Equatable, Sendable { case invalidKey, alreadyAssigned }
  public private(set) var web: [RouteTarget.ID: String] = [:]
  public private(set) var mail: [RouteTarget.ID: String] = [:]
  public private(set) var file: [RouteTarget.ID: String]?

  public init() {}

  public func assignments(for kind: RouteKind) -> [RouteTarget.ID: String] {
    switch kind { case .web: web; case .mail: mail; case .file: file ?? [:] }
  }

  fileprivate mutating func retainAssignments(where keep: (RouteTarget.ID) -> Bool) {
    web = web.filter { keep($0.key) }
    mail = mail.filter { keep($0.key) }
    file = file?.filter { keep($0.key) }
    if file?.isEmpty == true { file = nil }
  }

  public mutating func assign(_ input: String, to target: RouteTarget.ID, kind: RouteKind,
    replacingExisting: Bool = false) throws {
    let group = kind == .file ? Self.fileGroup(of: target) : nil
    guard kind != .file || group != nil else { throw AssignmentError.invalidKey }
    var keys = assignments(for: kind)
    let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if raw.isEmpty { keys.removeValue(forKey: target) }
    else {
      guard let key = Self.normalized(raw) else { throw AssignmentError.invalidKey }
      if let previous = keys.first(where: { $0.key != target && $0.value == key
        && (kind != .file || Self.fileGroup(of: $0.key) == group) }) {
        guard replacingExisting else { throw AssignmentError.alreadyAssigned }
        keys.removeValue(forKey: previous.key)
      }
      keys[target] = key
    }
    switch kind { case .web: web = keys; case .mail: mail = keys; case .file: file = keys.isEmpty ? nil : keys }
  }

  private func validate(_ keys: [RouteTarget.ID: String]) throws {
    guard keys.values.allSatisfy({ Self.normalized($0) == $0 }) else { throw AssignmentError.invalidKey }
    guard Set(keys.values).count == keys.count else { throw AssignmentError.alreadyAssigned }
  }

  fileprivate func validate() throws {
    try validate(web)
    try validate(mail)
    for (group, entries) in Dictionary(grouping: file ?? [:], by: { Self.fileGroup(of: $0.key) }) {
      guard group != nil else { throw AssignmentError.invalidKey }
      try validate(Dictionary(uniqueKeysWithValues: entries))
    }
  }

  fileprivate func sanitized() -> PickerKeys {
    var result = PickerKeys()
    result.web = Self.sanitizedAssignments(web)
    result.mail = Self.sanitizedAssignments(mail)
    if let file {
      var cleanFile: [RouteTarget.ID: String] = [:]
      for (group, entries) in Dictionary(grouping: file, by: { Self.fileGroup(of: $0.key) }) {
        guard group != nil else { continue }
        for (target, key) in Self.sanitizedAssignments(Dictionary(uniqueKeysWithValues: entries)) {
          cleanFile[target] = key
        }
      }
      result.file = cleanFile.isEmpty ? nil : cleanFile
    }
    return result
  }

  private static func sanitizedAssignments(_ assignments: [RouteTarget.ID: String]) -> [RouteTarget.ID: String] {
    var result: [RouteTarget.ID: String] = [:]
    var usedKeys = Set<String>()
    for (target, raw) in assignments.sorted(by: { $0.key < $1.key }) {
      guard let normalized = normalized(raw), usedKeys.insert(normalized).inserted else { continue }
      result[target] = normalized
    }
    return result
  }

  fileprivate static func fileGroup(of target: RouteTarget.ID) -> FileHandler.ID? {
    let parts = target.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0] == "file", !parts[2].isEmpty else { return nil }
    return UUID(uuidString: String(parts[1]))
  }

  private static func normalized(_ raw: String) -> String? {
    guard raw.utf8.count == 1, let value = raw.utf8.first else { return nil }
    switch value { case 48...57, 65...90: return raw; case 97...122: return raw.uppercased(); default: return nil }
  }
}

public struct RoutingPolicyStore: Sendable {
  public let file: URL
  private let fileSystem: any FileSystem

  public init(directory: URL, fileSystem: any FileSystem = FoundationFileSystem()) {
    file = directory.appending(path: "routing-policies.json")
    self.fileSystem = fileSystem
  }

  public func load() throws -> RoutingPolicies {
    guard fileSystem.fileExists(at: file) else { return RoutingPolicies() }
    return try JSONDecoder().decode(RoutingPolicies.self, from: fileSystem.read(from: file)).sanitized()
  }

  public func save(_ policies: RoutingPolicies) throws {
    try policies.validate()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(policies)
    try fileSystem.createDirectory(at: file.deletingLastPathComponent())
    try fileSystem.writeAtomically(data, to: file)
  }
}
