import AppKit
import CoreServices
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import PickViaCore

struct FileRoutingTests {
  @Test func savedApplicationPathMatchesTheAllowedDirectoryWithoutAURLHint() throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let app = try makeApplication(in: root, name: "Selected", id: "dev.fixture.file.selected")
    let other = try makeApplication(in: root, name: "Outside", id: "dev.fixture.file.outside")
    let catalog = FileCatalog(allowedPaths: [app])
    let group = FileHandler(name: "Text", matches: [.fileExtension("txt")], applications: [
      FileApplicationChoice(bundleIdentifier: "dev.fixture.file.selected", applicationPath: app.path)
    ])
    let saved = try JSONEncoder().encode(group)
    let loaded = try JSONDecoder().decode(FileHandler.self, from: saved)
    let snapshot = catalog.snapshot(for: nil, handler: loaded)
    #expect(snapshot.applications.map(\.id) == ["dev.fixture.file.selected"])
    #expect(catalog.application(at: other) == nil)
  }

  @Test func nativeReceiverDirectoryHintDoesNotTurnASuccessfulFileOpenIntoRecovery() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let appURL = try makeApplication(in: root, name: "Receiver", id: "dev.fixture.file.receiver")
    let source = root.appending(path: "Synthetic.txt")
    try Data("fixture".utf8).write(to: source)
    let catalog = FileCatalog()
    let app = try #require(catalog.application(at: URL(filePath: appURL.path)))
    let target = FileCatalog.target(for: app, in: nil, choice: nil)
    let launcher = FileLauncher(catalog: catalog) { _, _ in (app.id, appURL, 1234) }
    try await launcher.launch(url: source, application: app, target: target)
  }

  @Test func extensionsTakePriorityOverContentTypeAndCommonTypesConform() throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appending(path: "Résumé 100%.TXT")
    try Data("Synthetic text".utf8).write(to: source)
    let file = try #require(RoutedFile(url: source))
    let common = FileHandler(name: "Text", matches: [.contentType(UTType.text.identifier)])
    let suffix = FileHandler(name: "TXT", matches: [try #require(FileMatch(extension: ".TXT"))])
    #expect(FileHandler.matching(file, in: [common, suffix])?.id == suffix.id)
    #expect(FileHandler.matching(file, in: [common])?.id == common.id)
    #expect(file.url == source)
    #expect(file.suggestedMatch == .fileExtension("txt"))
    #expect(FileMatch(extension: "../txt") == nil)
    #expect(FileMatch(extension: " ") == nil)
  }

  @Test func fileBoundaryAcceptsDocumentsAndRejectsFoldersPackagesAndRemoteURLs() throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let document = root.appending(path: "Synthetic 100%.md")
    try Data("# Fixture".utf8).write(to: document)
    let package = root.appending(path: "Fixture.rtfd", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
    #expect(RoutedFile(url: document)?.url == document)
    #expect(RoutedFile(url: root) == nil)
    #expect(RoutedFile(url: package) == nil)
    #expect(RoutedFile(url: root.appending(path: "missing.md")) == nil)
    for text in ["file://server/private/tmp/item.txt", "file:///private/tmp/a.txt?q=1",
      "file:///private/tmp/a.txt#fragment", "https://fixture.invalid/a.txt"] {
      #expect(!RoutedFile.isLocalURL(try #require(URL(string: text))))
    }
    #expect(!FileMatch.contentType(UTType.folder.identifier).isValid)
    #expect(!FileMatch.contentType(UTType.unixExecutable.identifier).isValid)
  }

  @Test func selectedPathSurvivesNormalAppReplacementAndDoesNotSubstituteMissingInstallation() throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let selected = try makeApplication(in: root, name: "Chosen", id: "dev.fixture.file.chosen")
    let other = try makeApplication(in: root, name: "Other copy", id: "dev.fixture.file.chosen")
    let source = root.appending(path: "Synthetic.txt")
    try Data("fixture".utf8).write(to: source)
    let catalog = FileCatalog(lookup: { _ in [other] }, lookupType: { _ in [other] }, applicationURL: { _ in other })
    let app = try #require(catalog.application(at: selected))
    let group = FileHandler(name: "TXT", matches: [.fileExtension("txt")], applications: [
      FileApplicationChoice(bundleIdentifier: app.id, applicationPath: selected.path)
    ])
    let file = try #require(RoutedFile(url: source))
    #expect(catalog.snapshot(for: file, handler: group).applications.map { Self.physicalPath($0.applicationURL) } == [Self.physicalPath(selected)])
    try FileManager.default.removeItem(at: selected)
    #expect(catalog.snapshot(for: file, handler: group).targets.isEmpty)
    _ = try makeApplication(in: root, name: "Chosen", id: app.id)
    #expect(catalog.snapshot(for: file, handler: group).applications.map { Self.physicalPath($0.applicationURL) } == [Self.physicalPath(selected)])
    try FileManager.default.removeItem(at: selected)
    _ = try makeApplication(in: root, name: "Chosen", id: "dev.fixture.file.changed")
    #expect(catalog.snapshot(for: file, handler: group).targets.isEmpty)
  }

  @Test func choosingDefaultAfterHidingAndIncludingAppPinsThatShownInstallation() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let id = "dev.fixture.file.shared"
    let first = try makeApplication(in: root, name: "First copy", id: id)
    let second = try makeApplication(in: root, name: "Second copy", id: id)
    let source = root.appending(path: "Synthetic.txt")
    try Data("fixture".utf8).write(to: source)
    let file = try #require(RoutedFile(url: source))
    let originalCatalog = FileCatalog(lookup: { _ in [first] }, lookupType: { _ in [first] },
      applicationURL: { _ in first })
    var group = FileHandler(name: "TXT", matches: [.fileExtension("txt")])
    // These are the choices produced by the visibility toggle before a default is selected.
    group.applications = [.init(bundleIdentifier: id, isIncluded: false)]
    #expect(originalCatalog.snapshot(for: file, handler: group).targets.isEmpty)
    group.applications[0].isIncluded = true
    let candidates = originalCatalog.applications(matches: group.matches, sample: file, choices: group.applications)
    let targetID = FileCatalog.targetID(handlerID: group.id, appID: id)
    group.applyPolicy(RoutingPolicy(usualAction: .open(targetID)), pinning: candidates)
    #expect(group.applications[0].applicationPath == Self.physicalPath(first))
    let request = RoutingRequest(kind: .file, url: source)
    #expect(RoutingPolicyEvaluator.decide(request, policy: group.policy,
      available: originalCatalog.snapshot(for: file, handler: group)).outcome == .open(targetID))

    // Launch Services now knows another copy, but the user's selected copy is gone.
    try FileManager.default.removeItem(at: first)
    let replacementCatalog = FileCatalog(lookup: { _ in [second] }, lookupType: { _ in [second] },
      applicationURL: { _ in second })
    let restored = try JSONDecoder().decode(FileHandler.self, from: JSONEncoder().encode(group))
    #expect(replacementCatalog.snapshot(for: file, handler: restored).targets.isEmpty)
    #expect(RoutingPolicyEvaluator.decide(request, policy: restored.policy,
      available: replacementCatalog.snapshot(for: file, handler: restored)).outcome == .choose)

    // Explicitly choosing the replacement restores exactly one ordinary delivery.
    let selected = try #require(replacementCatalog.application(at: second))
    group.applications[0] = FileApplicationChoice(bundleIdentifier: id, applicationPath: selected.applicationURL.path)
    let snapshot = replacementCatalog.snapshot(for: file, handler: group)
    let target = try #require(snapshot.targets.first)
    #expect(RoutingPolicyEvaluator.decide(request, policy: group.policy, available: snapshot).outcome == .open(targetID))
    let deliveries = FileDeliveryCounter()
    let launcher = FileLauncher(catalog: replacementCatalog) { url, _ in
      #expect(Self.physicalPath(url) == Self.physicalPath(second))
      await deliveries.record()
      return (id, second, 1234)
    }
    _ = try await launcher.launch(url: source, application: selected, target: target)
    let count = await deliveries.count
    #expect(count == 1)
  }

  @Test func candidateInclusionOrderAndDefaultPersistWithoutChangingSystemAssociations() throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = try makeApplication(in: root, name: "First", id: "dev.fixture.file.first")
    let second = try makeApplication(in: root, name: "Second", id: "dev.fixture.file.second")
    let urls = [first, second]
    let catalog = FileCatalog(lookup: { _ in urls }, lookupType: { _ in urls }, applicationURL: { id in
      id == "dev.fixture.file.first" ? first : second
    })
    var group = FileHandler(name: "TXT", matches: [.fileExtension("txt")], applications: [
      .init(bundleIdentifier: "dev.fixture.file.first", isIncluded: false),
      .init(bundleIdentifier: "dev.fixture.file.second", applicationPath: second.path)
    ])
    group.pickerOrder = ["dev.fixture.file.second", "dev.fixture.file.first"]
    let defaultID = FileCatalog.targetID(handlerID: group.id, appID: "dev.fixture.file.second")
    group.policy.usualAction = .open(defaultID)
    var settings = RoutingPolicies()
    settings.fileHandlers = [group]
    try settings.validate()
    let saved = try JSONEncoder().encode(settings)
    let loaded = try JSONDecoder().decode(RoutingPolicies.self, from: saved)
    let restored = try #require(loaded.fileHandlers?.first)
    #expect(restored == group)
    #expect(catalog.applications(matches: restored.matches, sample: nil, choices: restored.applications,
      pickerOrder: restored.pickerOrder).map(\.id) == ["dev.fixture.file.second", "dev.fixture.file.first"])
    let snapshot = catalog.snapshot(for: nil, handler: restored)
    #expect(snapshot.targets.map(\.id) == [defaultID])
    #expect(snapshot.applications.map { Self.physicalPath($0.applicationURL) } == [Self.physicalPath(second)])
  }

  @Test func documentLaunchTransfersOriginalURLAndKeepsUncertainDeliveryExplicit() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let appURL = try makeApplication(in: root, name: "Receiver", id: "dev.fixture.file.receiver")
    let source = root.appending(path: "Synthetic 100%.txt")
    try Data("fixture".utf8).write(to: source)
    let catalog = FileCatalog()
    let app = try #require(catalog.application(at: appURL))
    let target = FileCatalog.target(for: app, in: nil, choice: nil)
    let launcher = FileLauncher(catalog: catalog) { url, configuration in
      #expect(Self.physicalPath(url) == Self.physicalPath(appURL))
      #expect(!configuration.isForPrinting)
      #expect(!configuration.allowsRunningApplicationSubstitution)
      #expect(configuration.appleEvent?.eventID == AEEventID(kAEOpenDocuments))
      #expect(configuration.appleEvent?.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?
        .atIndex(1)?.fileURLValue == source)
      return (app.id, appURL, 1234)
    }
    try await launcher.launch(url: source, application: app, target: target)
    let uncertain = FileLauncher(catalog: catalog) { _, _ in (app.id, root.appending(path: "Other.app"), 4321) }
    await #expect(throws: FileRouteError.possiblyOpened) {
      try await uncertain.launch(url: source, application: app, target: target)
    }
    let refused = FileLauncher(catalog: catalog) { _, _ in throw CocoaError(.fileReadNoPermission) }
    await #expect(throws: FileRouteError.dispatchFailed) {
      try await refused.launch(url: source, application: app, target: target)
    }
    try FileManager.default.removeItem(at: source)
    await #expect(throws: FileRouteError.unavailable) {
      try await launcher.launch(url: source, application: app, target: target)
    }
  }

  @Test func multipleCopiesSelectLaunchServicesDefaultOrFirstSortedCopy() throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let id = "dev.fixture.file.multi"
    let first = try makeApplication(in: root, name: "Alpha", id: id)
    let second = try makeApplication(in: root, name: "Beta", id: id)
    let source = root.appending(path: "Sample.txt")
    try Data("fixture".utf8).write(to: source)
    let file = try #require(RoutedFile(url: source))

    let preferredSecond = FileCatalog(
      lookup: { _ in [first, second] },
      lookupType: { _ in [] },
      applicationURL: { _ in second }
    ).snapshot(for: file, handler: FileHandler(name: "TXT", matches: [.fileExtension("txt")]))
    #expect(preferredSecond.applications.map { Self.physicalPath($0.applicationURL) } == [Self.physicalPath(second)])

    let fallbackSorted = FileCatalog(
      lookup: { _ in [second, first] },
      lookupType: { _ in [] },
      applicationURL: { _ in nil }
    ).snapshot(for: file, handler: FileHandler(name: "TXT", matches: [.fileExtension("txt")]))
    #expect(fallbackSorted.applications.map { Self.physicalPath($0.applicationURL) } == [Self.physicalPath(first)])
  }

  @Test func isListedBySystemRequiresPickViaBundleForEveryMatch() throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let pickViaID = "dev.bozhenpeng.PickVia.fixture"
    let pickViaApp = try makeApplication(in: root, name: "PickVia", id: pickViaID)
    let otherApp = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")

    let alwaysListed = FileCatalog(
      pickViaBundleIdentifier: pickViaID,
      lookupType: { _ in [otherApp, pickViaApp] }
    )
    #expect(alwaysListed.isListedBySystem(matches: [.fileExtension("pdf")]))
    #expect(alwaysListed.isListedBySystem(matches: [.contentType(UTType.pdf.identifier)]))
    #expect(!alwaysListed.isListedBySystem(matches: []))

    let onlyOtherListed = FileCatalog(
      pickViaBundleIdentifier: pickViaID,
      lookupType: { _ in [otherApp] }
    )
    #expect(!onlyOtherListed.isListedBySystem(matches: [.fileExtension("pdf")]))

    let emptyLookup = FileCatalog(
      pickViaBundleIdentifier: pickViaID,
      lookupType: { _ in [] }
    )
    #expect(!emptyLookup.isListedBySystem(matches: [.fileExtension("pdf")]))

    let partialLookup = FileCatalog(
      pickViaBundleIdentifier: pickViaID,
      lookupType: { type in type == .pdf ? [pickViaApp] : [otherApp] }
    )
    #expect(!partialLookup.isListedBySystem(matches: [.fileExtension("pdf"), .fileExtension("customunknownext")]))
  }

  private static func physicalPath(_ url: URL) -> String {
    url.resolvingSymlinksInPath().standardizedFileURL.path
  }

  private func makeRoot() throws -> URL {
    let root = URL(filePath: "/private/tmp", directoryHint: .isDirectory).appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    return root
  }

  private func makeApplication(in root: URL, name: String, id: String) throws -> URL {
    let app = root.appending(path: name + ".app", directoryHint: .isDirectory)
    let binary = app.appending(path: "Contents/MacOS/Receiver")
    try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
    let info = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": "Receiver"]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      .write(to: app.appending(path: "Contents/Info.plist"))
    try Data("Synthetic fixture".utf8).write(to: binary)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
    return app
  }
}

private actor FileDeliveryCounter {
  private(set) var count = 0
  func record() { count += 1 }
}
