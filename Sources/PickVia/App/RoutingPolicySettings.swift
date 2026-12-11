import AppKit
import CoreServices
import Observation
import PickViaCore

@MainActor
@Observable
public final class RoutingPolicySettings {
  public private(set) var policies = RoutingPolicies()
  public private(set) var couldNotLoad = false
  private let store: RoutingPolicyStore?
  public let fileCatalog: FileCatalog

  public init(store: RoutingPolicyStore? = nil, fileCatalog: FileCatalog = FileCatalog()) {
    self.store = store
    self.fileCatalog = fileCatalog
    do { if let store { policies = try store.load() } }
    catch { couldNotLoad = true }
  }

  func save(_ policy: RoutingPolicy, for kind: RouteKind) throws {
    var updated = policies
    updated[kind] = policy
    try commit(updated)
  }

  func saveWebmail(_ destinations: [WebmailDestination]) throws {
    var updated = policies
    updated.webmailDestinations = destinations.isEmpty ? nil : destinations
    try commit(updated)
  }

  var fileHandlers: [FileHandler] { policies.fileHandlers ?? [] }

  func saveFileHandlers(_ handlers: [FileHandler]) throws {
    var updated = policies
    updated.fileHandlers = handlers.isEmpty ? nil : handlers
    updated.removePickerCustomizations(forFileGroups: Set(fileHandlers.map(\.id)).subtracting(handlers.map(\.id)))
    try commit(updated)
  }

  func saveFileHandler(_ handler: FileHandler) throws {
    var handlers = fileHandlers
    if let index = handlers.firstIndex(where: { $0.id == handler.id }) { handlers[index] = handler }
    else { handlers.append(handler) }
    try saveFileHandlers(handlers)
  }

  func fileRouting(for request: RoutingRequest, allowingFiles: Bool = true) -> (RoutingTargetSnapshot, RoutingPolicy) {
    guard allowingFiles, fileCatalog.acceptsInput(request.url), let file = RoutedFile(url: request.url) else {
      return (.init(applications: [], targets: []), RoutingPolicy())
    }
    let handler = FileHandler.match(file, in: fileHandlers)?.handler
    return (fileCatalog.snapshot(for: file, handler: handler), handler?.policy ?? RoutingPolicy())
  }

  func savePickerCustomization(key: String, style: PickerTargetStyle, for target: RouteTarget.ID, kind: RouteKind,
    retaining targetIDs: Set<RouteTarget.ID>, replacingExistingKey: Bool = false) throws {
    var updated = policies
    updated.retainPickerCustomizations(for: targetIDs)
    var assignments = updated.pickerKeys ?? PickerKeys()
    try assignments.assign(key, to: target, kind: kind, replacingExisting: replacingExistingKey)
    updated.pickerKeys = assignments
    var styles = updated.pickerStyles ?? [:]
    styles[target] = style == .init() ? nil : style
    updated.pickerStyles = styles.isEmpty ? nil : styles
    try commit(updated)
  }

  func prunePickerCustomizations(retaining targetIDs: Set<RouteTarget.ID>) throws {
    var updated = policies
    updated.retainPickerCustomizations(for: targetIDs)
    if updated != policies { try commit(updated) }
  }

  private func commit(_ updated: RoutingPolicies) throws {
    if let store {
      guard !couldNotLoad else { throw RoutingPolicyError.couldNotLoad }
      try store.save(updated)
    } else {
      try updated.validate()
    }
    policies = updated
  }
}

enum SystemRoutingContext {
  @MainActor
  static func capture() -> RoutingContext {
    let event = NSAppleEventManager.shared().currentAppleEvent
    let sender = event?.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value
    let source = sender.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
    let flags = NSEvent.modifierFlags
    let recognized: [(NSEvent.ModifierFlags, RoutingModifier)] = [(.command, .command), (.option, .option),
      (.shift, .shift), (.control, .control), (.function, .function)]
    return RoutingContext(sourceBundleIdentifier: source,
      modifiers: Set(recognized.compactMap { flags.contains($0.0) ? $0.1 : nil }))
  }
}
