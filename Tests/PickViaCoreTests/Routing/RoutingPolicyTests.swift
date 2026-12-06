import Foundation
import XCTest
@testable import PickViaCore

final class RoutingPolicyTests: XCTestCase {
  private let work = "com.google.Chrome||normal"
  private let personal = "com.microsoft.edgemac||normal"

  private var snapshot: RoutingTargetSnapshot {
    let apps = [("com.google.Chrome", "Work"), ("com.microsoft.edgemac", "Personal")].map { id, name in
      RoutedApplication(id: id, displayName: name, bundleIdentifier: id,
        capabilities: [.browser(family: .chromium, isAvailable: true)], applicationURL: URL(filePath: "/Applications/\(name).app"))
    }
    let targets = zip(apps, [work, personal]).enumerated().map { index, pair in
      RouteTarget(id: pair.1, browserID: pair.0.id, label: pair.0.displayName,
        profileIdentifier: nil, profileDisplayName: nil, mode: .normal, isEnabled: true,
        sortOrder: index, origin: .detected, availability: .available)
    }
    return .init(applications: apps, targets: targets)
  }

  func testDefaultAsksAndAnExplicitDefaultOpensWithoutASecondConfirmation() {
    let request = RoutingRequest(kind: .web, url: URL(string: "https://work.invalid/path")!)
    XCTAssertEqual(RoutingPolicyEvaluator.decide(request, policy: .init(), available: snapshot).outcome, .choose)
    XCTAssertEqual(RoutingPolicyEvaluator.decide(request, policy: .init(usualAction: .open(work)), available: snapshot).outcome, .open(work))
  }

  func testFirstEnabledMatchingRuleWinsAndOrderIsPreservedInCurrentConfiguration() throws {
    let request = RoutingRequest(kind: .web, url: URL(string: "https://child.work.invalid/project/one")!)
    let rule = RoutingRule(name: "Work projects", conditions: [.host("work.invalid", includeSubdomains: true), .path("/project/*")], action: .open(work))
    let policy = RoutingPolicy(usualAction: .open(personal), rules: [
      .init(name: "Disabled", isEnabled: false, conditions: [], action: .open(personal)), rule,
      .init(name: "Later", conditions: [], action: .open(personal))
    ])
    let policies = RoutingPolicies(web: policy)
    let decoded = try JSONDecoder().decode(RoutingPolicies.self, from: JSONEncoder().encode(policies))
    try decoded.validate()
    XCTAssertEqual(decoded, policies)
    let decision = RoutingPolicyEvaluator.decide(request, policy: decoded.web, available: snapshot)
    XCTAssertEqual(decision.outcome, .open(work))
    XCTAssertEqual(decision.matchedRuleID, rule.id)
    XCTAssertEqual(decision.earlierExceptions.map(\.reason), [.disabled])
  }

  func testDomainMatchesAreBoundedAndSourceAndModifierConditionsRemainRequired() {
    let rule = RoutingRule(name: "Work", conditions: [.host("work.invalid", includeSubdomains: true),
      .sourceApps(["dev.fixture.One", "dev.fixture.Two"]), .modifiers([.option])], action: .open(work))
    let policy = RoutingPolicy(rules: [rule])
    for (host, source, modifiers, expected) in [
      ("work.invalid", "dev.fixture.One", Set([RoutingModifier.option]), RoutingDecision.Outcome.open(work)),
      ("sub.work.invalid", "dev.fixture.Two", Set([RoutingModifier.option]), .open(work)),
      ("evilwork.invalid", "dev.fixture.One", Set([RoutingModifier.option]), .choose),
      ("work.invalid", "dev.fixture.Unknown", Set([RoutingModifier.option]), .choose),
      ("work.invalid", "dev.fixture.One", Set<RoutingModifier>(), .choose)
    ] {
      let request = RoutingRequest(kind: .web, url: URL(string: "https://\(host)/")!,
        context: .init(sourceBundleIdentifier: source, modifiers: modifiers))
      XCTAssertEqual(RoutingPolicyEvaluator.decide(request, policy: policy, available: snapshot).outcome, expected)
    }
    let unknown = RoutingRequest(kind: .web, url: URL(string: "https://work.invalid/")!)
    XCTAssertEqual(RoutingPolicyEvaluator.decide(unknown, policy: policy, available: snapshot).earlierExceptions.first?.reason, .sourceUnknown)
  }

  func testPathGlobPreservesEscapedSeparatorsLiteralEscapesAndSegmentBoundaries() {
    for (pattern, path, matched) in [
      ("/project/*", "/project/a", true), ("/project/*", "/project/a/b", false),
      ("/project/**", "/project/a/b", true), ("/project/**/readme", "/project/readme", true),
      ("/project/a%2Fb", "/project/a%2Fb", true), ("/project/a%2Fb", "/project/a/b", false),
      ("/project/a%2Fb", "/project/a%2fb", false), ("/project/a%252Fb", "/project/a%252Fb", true)
    ] {
      let request = RoutingRequest(kind: .web, url: URL(string: "https://work.invalid" + path)!)
      let policy = RoutingPolicy(rules: [.init(name: "Path", conditions: [.path(pattern)], action: .open(work))])
      XCTAssertEqual(RoutingPolicyEvaluator.decide(request, policy: policy, available: snapshot).outcome,
        matched ? .open(work) : .choose, pattern + " " + path)
    }
  }

  func testMailDomainsIncludeQueryRecipientsAndDoNotPartiallyMatchMixedAccounts() {
    let app = RoutedApplication(id: "dev.fixture.Mail", displayName: "Mail", bundleIdentifier: "dev.fixture.Mail",
      capabilities: [.mail(isAvailable: true)], applicationURL: URL(filePath: "/Applications/Mail.app"))
    let target = RouteTarget(id: "mailto|dev.fixture.Mail", applicationID: app.id, label: "Mail", isEnabled: true,
      sortOrder: 0, origin: .detected, availability: .available, capability: .mail)
    let available = RoutingTargetSnapshot(applications: [app], targets: [target])
    let policy = RoutingPolicy(rules: [.init(name: "Work mail", conditions: [.host("work.invalid", includeSubdomains: true)], action: .open(target.id))])
    for (value, matched) in [
      ("mailto:one@work.invalid?cc=two%40child.work.invalid", true),
      ("mailto:?to=one%40work.invalid&bcc=two%40work.invalid", true),
      ("mailto:one@work.invalid?cc=two%40personal.invalid", false), ("mailto:bad-address", false)
    ] {
      let request = RoutingRequest(kind: .mail, url: URL(string: value)!)
      XCTAssertEqual(RoutingPolicyEvaluator.decide(request, policy: policy, available: available).outcome,
        matched ? .open(target.id) : .choose)
    }
  }

  func testExplicitChooseSkipsRulesAndUnavailableDefaultsKeepOtherTargetsAvailable() {
    let request = RoutingRequest(kind: .web, url: URL(string: "https://work.invalid/")!, intent: .choose)
    let policy = RoutingPolicy(usualAction: .open(work), rules: [.init(name: "Every link", action: .open(personal))])
    let decision = RoutingPolicyEvaluator.decide(request, policy: policy, available: snapshot)
    XCTAssertEqual(decision.outcome, .choose)
    XCTAssertNil(decision.matchedRuleName)
    XCTAssertEqual(decision.trace.explanation, .userRequestedChooser)
    let missing = RoutingPolicyEvaluator.decide(.init(kind: .web, url: request.url),
      policy: .init(usualAction: .open("missing")), available: snapshot)
    XCTAssertEqual(missing.explanation, .targetUnavailable)
    XCTAssertEqual(missing.snapshot.targets.map(\.id), [work, personal])
  }

  func testConfigurationRejectsInvalidSourceIdentifiers() {
    for identifier in ["dev.fixture.One\ndev.fixture.Two", " dev.fixture.One", "dev fixture"] {
      XCTAssertThrowsError(try RoutingPolicy(rules: [.init(name: "Invalid", conditions: [.sourceApp(identifier)])]).validate())
    }
  }

  func testFileShortcutKeysAreScopedToTheirFormatAndPersist() throws {
    let first = UUID(), second = UUID()
    let a = "file|\(first)|dev.fixture.App", b = "file|\(second)|dev.fixture.App"
    var keys = PickerKeys()
    try keys.assign("x", to: a, kind: .file)
    try keys.assign("X", to: b, kind: .file)
    XCTAssertEqual(keys.assignments(for: .file), [a: "X", b: "X"])
    XCTAssertThrowsError(try keys.assign("X", to: "file|\(first)|dev.fixture.Other", kind: .file))
    try keys.assign("X", to: "file|\(first)|dev.fixture.Other", kind: .file, replacingExisting: true)
    XCTAssertNil(keys.assignments(for: .file)[a])
    XCTAssertEqual(try JSONDecoder().decode(PickerKeys.self, from: JSONEncoder().encode(keys)), keys)
  }

  func testLoadSanitizesInvalidPolicyEntriesWhileKeepingValidRules() throws {
    let directory = URL(fileURLWithPath: "/private/tmp/PickViaPolicySanitize-\(UUID())", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let validRule = RoutingRule(name: "Work", conditions: [.host("work.invalid", includeSubdomains: false)], action: .open(work))
    let invalidRule = RoutingRule(name: "   ", conditions: [], action: .open(personal))
    let duplicateRule = RoutingRule(id: validRule.id, name: "Duplicate ID", conditions: [], action: .open(personal))
    var raw = RoutingPolicies(web: RoutingPolicy(usualAction: .open(work), rules: [validRule, invalidRule, duplicateRule]))
    raw.pickerStyles = [work: .init(name: "Valid Label"), personal: .init(name: "\nBad\t")]
    let store = RoutingPolicyStore(directory: directory)
    try JSONEncoder().encode(raw).write(to: store.file)

    let loaded = try store.load()
    XCTAssertEqual(loaded.web.usualAction, .open(work))
    XCTAssertEqual(loaded.web.rules, [validRule])
    XCTAssertEqual(loaded.pickerStyles, [work: .init(name: "Valid Label")])
  }

  func testSanitizationAllowsValidReplacementAfterInvalidDuplicateIDAndDowngradesDroppedPinnedFileAction() throws {
    let directory = URL(fileURLWithPath: "/private/tmp/PickViaPolicySanitizeOrder-\(UUID())", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let sharedRuleID = UUID()
    let invalidFirstRule = RoutingRule(id: sharedRuleID, name: "  ", conditions: [], action: .open(personal))
    let validReplacementRule = RoutingRule(id: sharedRuleID, name: "Valid", conditions: [.host("work.invalid", includeSubdomains: false)], action: .open(work))

    let invalidWebmail = WebmailDestination(provider: .gmail, browserTargetID: "   ")
    let validWebmail = WebmailDestination(provider: .gmail, browserTargetID: work)

    let sharedHandlerID = UUID()
    let droppedPinnedHandler = FileHandler(
      id: sharedHandlerID,
      name: "Dropped Bad Handler",
      matches: [.fileExtension("bad extension")],
      applications: [],
      policy: RoutingPolicy(usualAction: .ask)
    )
    let validPinnedAppID = "dev.fixture.Editor"
    let droppedPinnedAppID = "dev.fixture.BrokenPinned"
    let validHandler = FileHandler(
      id: sharedHandlerID,
      name: "Markdown",
      matches: [.fileExtension("md")],
      applications: [
        FileApplicationChoice(bundleIdentifier: droppedPinnedAppID, applicationPath: "relative/Broken.app", isIncluded: true),
        FileApplicationChoice(bundleIdentifier: validPinnedAppID, applicationPath: "relative/BadCopy.app", isIncluded: true),
        FileApplicationChoice(bundleIdentifier: validPinnedAppID, applicationPath: "/Applications/Editor.app", isIncluded: true),
      ],
      policy: RoutingPolicy(usualAction: .open(FileCatalog.targetID(handlerID: sharedHandlerID, appID: droppedPinnedAppID)))
    )

    var raw = RoutingPolicies(web: RoutingPolicy(usualAction: .open(work), rules: [invalidFirstRule, validReplacementRule]))
    raw.webmailDestinations = [invalidWebmail, validWebmail]
    raw.fileHandlers = [droppedPinnedHandler, validHandler]

    let store = RoutingPolicyStore(directory: directory)
    try JSONEncoder().encode(raw).write(to: store.file)

    let loaded = try store.load()
    XCTAssertEqual(loaded.web.rules, [validReplacementRule])
    XCTAssertEqual(loaded.webmailDestinations, [validWebmail])
    let loadedHandler = try XCTUnwrap(loaded.fileHandlers?.first)
    XCTAssertEqual(loaded.fileHandlers?.count, 1)
    XCTAssertEqual(loadedHandler.id, sharedHandlerID)
    XCTAssertEqual(loadedHandler.applications, [
      FileApplicationChoice(bundleIdentifier: validPinnedAppID, applicationPath: "/Applications/Editor.app", isIncluded: true)
    ])
    XCTAssertEqual(loadedHandler.policy.usualAction, .ask)
  }
}
