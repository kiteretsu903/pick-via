import AppKit
import Foundation
import UniformTypeIdentifiers

public struct FileCatalog: Sendable {
  private let lookup: @Sendable (URL) -> [URL]
  private let lookupType: @Sendable (UTType) -> [URL]
  private let applicationURL: @Sendable (String) -> URL?
  private let allowedPaths: Set<String>?
  private let ownBundleIDs: Set<String>
  private let routerBundleIDs: Set<String>
  private let allowsInput: @Sendable (URL) -> Bool

  public init(pickViaBundleIdentifier: String = Bundle.main.bundleIdentifier ?? "",
    lookup: @escaping @Sendable (URL) -> [URL] = { NSWorkspace.shared.urlsForApplications(toOpen: $0) },
    lookupType: @escaping @Sendable (UTType) -> [URL] = { NSWorkspace.shared.urlsForApplications(toOpen: $0) },
    applicationURL: @escaping @Sendable (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
    allowedPaths: Set<URL>? = nil, allowsInput: @escaping @Sendable (URL) -> Bool = { _ in true }) {
    self.lookup = lookup
    self.lookupType = lookupType
    self.applicationURL = applicationURL
    self.allowedPaths = allowedPaths.map { Set($0.map { $0.resolvingSymlinksInPath().standardizedFileURL.path }) }
    self.allowsInput = allowsInput
    self.routerBundleIDs = pickViaBundleIdentifier.isEmpty ? ["dev.bozhenpeng.PickVia"] : [pickViaBundleIdentifier]
    #if PICKVIA_E2E_AUTOMATION
      let routers: Set<String> = [pickViaBundleIdentifier, "dev.bozhenpeng.PickVia", "dev.bozhenpeng.PickVia.E2E"]
      ownBundleIDs = allowedPaths == nil
        ? routers.union(["dev.bozhenpeng.PickVia.E2E.ReceiverWork", "dev.bozhenpeng.PickVia.E2E.ReceiverPersonal"])
        : routers
    #else
      ownBundleIDs = [pickViaBundleIdentifier, "dev.bozhenpeng.PickVia"]
    #endif
  }

  public func acceptsInput(_ url: URL) -> Bool { allowsInput(url) }

  /// Returns `true` when Launch Services lists this PickVia bundle identifier for every match in `matches`.
  public func isListedBySystem(matches: [FileMatch]) -> Bool {
    guard !matches.isEmpty else { return false }
    return matches.allSatisfy { match in
      guard let type = Self.utType(for: match) else { return false }
      return lookupType(type).contains { url in
        guard let bundle = Self.bundleInfo(at: url) else { return false }
        return routerBundleIDs.contains(bundle.identifier)
      }
    }
  }

  private static func utType(for match: FileMatch) -> UTType? {
    switch match {
    case .fileExtension(let suffix): UTType(filenameExtension: suffix)
    case .contentType(let identifier): UTType(identifier)
    }
  }

  private static func bundleInfo(at location: URL) -> (url: URL, identifier: String, info: [String: Any])? {
    let url = location.resolvingSymlinksInPath().standardizedFileURL
    guard RoutedFile.isLocalURL(url), url.pathExtension.lowercased() == "app",
      let bytes = try? Data(contentsOf: url.appending(path: "Contents/Info.plist")),
      let info = try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil) as? [String: Any],
      let identifier = info["CFBundleIdentifier"] as? String, !identifier.isEmpty
    else { return nil }
    return (url, identifier, info)
  }

  public func application(at location: URL) -> RoutedApplication? {
    guard let bundle = Self.bundleInfo(at: location), allowedPaths?.contains(bundle.url.path) != false,
      !ownBundleIDs.contains(bundle.identifier), let executable = bundle.info["CFBundleExecutable"] as? String,
      !executable.isEmpty, executable != ".", executable != "..", !executable.contains("/"),
      FileManager.default.isExecutableFile(atPath: bundle.url.appending(path: "Contents/MacOS/" + executable).path)
    else { return nil }
    let name = bundle.info["CFBundleDisplayName"] as? String ?? bundle.info["CFBundleName"] as? String
      ?? bundle.url.deletingPathExtension().lastPathComponent
    return RoutedApplication(id: bundle.identifier, displayName: name, bundleIdentifier: bundle.identifier,
      capabilities: [.file(isAvailable: true)], applicationURL: bundle.url)
  }

  public func applications(matches: [FileMatch], sample: RoutedFile?, choices: [FileApplicationChoice],
    pickerOrder: [RoutedApplication.ID]? = nil) -> [RoutedApplication] {
    var locations = matches.flatMap { Self.utType(for: $0).map(lookupType) ?? [] }
    if let sample {
      guard acceptsInput(sample.url) else { return [] }
      locations += lookup(sample.url)
      if let type = sample.contentType { locations += lookupType(type) }
    }
    let claimedIDs = Set(choices.map(\.id))
    var configured: [RoutedApplication] = []
    for choice in choices {
      let url = choice.applicationPath.map { URL(filePath: $0) } ?? applicationURL(choice.id)
      guard let url, let app = application(at: url), app.id == choice.id else { continue }
      configured.append(app)
    }
    let discovered = Set(locations.map { $0.resolvingSymlinksInPath().standardizedFileURL })
      .compactMap(application(at:)).filter { !claimedIDs.contains($0.id) }
    let byID = Dictionary(grouping: discovered, by: \.id)
    let preferred = byID.compactMap { id, copies -> RoutedApplication? in
      if copies.count == 1 { return copies[0] }
      let defaultPath = applicationURL(id)?.resolvingSymlinksInPath().standardizedFileURL.path
      if let defaultCopy = copies.first(where: { $0.applicationURL.path == defaultPath }) {
        return defaultCopy
      }
      return copies.min { $0.applicationURL.path < $1.applicationURL.path }
    }
    let alphabetical = (configured + preferred).sorted {
      let order = $0.displayName.localizedStandardCompare($1.displayName)
      return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
    }
    return PickerApplicationOrder.applying(pickerOrder, to: alphabetical)
  }

  public func snapshot(for item: RoutedFile?, handler: FileHandler?) -> RoutingTargetSnapshot {
    let choices = handler?.applications ?? []
    let applications = applications(matches: handler?.matches ?? [], sample: item, choices: choices,
      pickerOrder: handler?.pickerOrder)
    let targets = applications.enumerated().compactMap { index, app -> RouteTarget? in
      let choice = choices.first { $0.id == app.id }
      guard choice?.isIncluded != false else { return nil }
      return Self.target(for: app, in: handler?.id, choice: choice, sortOrder: index)
    }
    let targetIDs = Set(targets.map(\.applicationID))
    return RoutingTargetSnapshot(applications: applications.filter { targetIDs.contains($0.id) }, targets: targets)
  }

  public static func target(for app: RoutedApplication, in handlerID: FileHandler.ID?, choice: FileApplicationChoice?,
    sortOrder: Int = 0) -> RouteTarget {
    RouteTarget(id: targetID(handlerID: handlerID, appID: app.id), applicationID: app.id,
      label: app.displayName, isEnabled: choice?.isIncluded ?? true, sortOrder: sortOrder,
      origin: choice?.applicationPath != nil ? .manual : .detected, availability: .available,
      capability: .file(handlerID: handlerID))
  }

  public static func targetID(handlerID: UUID?, appID: String) -> RouteTarget.ID {
    "file|\(handlerID?.uuidString ?? "system")|\(appID)"
  }
}
