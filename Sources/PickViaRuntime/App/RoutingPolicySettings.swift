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
  package var onPoliciesSaved: (@MainActor () -> Void)?

  public init(store: RoutingPolicyStore? = nil, fileCatalog: FileCatalog = FileCatalog()) {
    self.store = store
    self.fileCatalog = fileCatalog
    do { if let store { policies = try store.load() } }
    catch { couldNotLoad = true }
  }

  package func reloadFromStore() {
    guard let store else { return }
    if let loaded = try? store.load() {
      policies = loaded
      couldNotLoad = false
    }
  }

  package func save(_ policy: RoutingPolicy, for kind: RouteKind) throws {
    try mutatePolicies { $0[kind] = policy }
  }

  package func saveWebmail(_ destinations: [WebmailDestination]) throws {
    try mutatePolicies {
      $0.webmailDestinations = destinations.isEmpty ? nil : destinations
    }
  }

  package var fileHandlers: [FileHandler] { policies.fileHandlers ?? [] }

  package func saveFileHandlers(_ handlers: [FileHandler]) throws {
    try mutatePolicies { current in
      let previousIDs = Set((current.fileHandlers ?? []).map(\.id))
      current.fileHandlers = handlers.isEmpty ? nil : handlers
      current.removePickerCustomizations(
        forFileGroups: previousIDs.subtracting(handlers.map(\.id))
      )
    }
  }

  package func saveFileHandler(_ handler: FileHandler) throws {
    try mutatePolicies { current in
      var handlers = current.fileHandlers ?? []
      let previousIDs = Set(handlers.map(\.id))
      if let index = handlers.firstIndex(where: { $0.id == handler.id }) {
        handlers[index] = handler
      } else {
        handlers.append(handler)
      }
      current.fileHandlers = handlers.isEmpty ? nil : handlers
      current.removePickerCustomizations(
        forFileGroups: previousIDs.subtracting(handlers.map(\.id))
      )
    }
  }

  package func fileRouting(for request: RoutingRequest, allowingFiles: Bool = true) -> (RoutingTargetSnapshot, RoutingPolicy) {
    guard allowingFiles, fileCatalog.acceptsInput(request.url), let file = RoutedFile(url: request.url) else {
      return (.init(applications: [], targets: []), RoutingPolicy())
    }
    let handler = FileHandler.match(file, in: fileHandlers)?.handler
    return (fileCatalog.snapshot(for: file, handler: handler), handler?.policy ?? RoutingPolicy())
  }

  package func savePickerCustomization(key: String, style: PickerTargetStyle, for target: RouteTarget.ID, kind: RouteKind,
    retaining targetIDs: Set<RouteTarget.ID>, replacingExistingKey: Bool = false) throws {
    try mutatePolicies { current in
      current.retainPickerCustomizations(for: targetIDs)
      var assignments = current.pickerKeys ?? PickerKeys()
      try assignments.assign(key, to: target, kind: kind, replacingExisting: replacingExistingKey)
      current.pickerKeys = assignments
      var styles = current.pickerStyles ?? [:]
      styles[target] = style == .init() ? nil : style
      current.pickerStyles = styles.isEmpty ? nil : styles
    }
  }

  package func prunePickerCustomizations(retaining targetIDs: Set<RouteTarget.ID>) throws {
    try mutatePolicies(saveOnlyIfChanged: true) { current in
      current.retainPickerCustomizations(for: targetIDs)
    }
  }

  private func mutatePolicies(
    saveOnlyIfChanged: Bool = false,
    _ transform: (inout RoutingPolicies) throws -> Void
  ) throws {
    if let store {
      guard !couldNotLoad else { throw RoutingPolicyError.couldNotLoad }
      let result = try store.update(saveOnlyIfChanged: saveOnlyIfChanged, transform)
      policies = result.policies
      if result.didSave {
        onPoliciesSaved?()
      }
    } else {
      var updated = policies
      try transform(&updated)
      if saveOnlyIfChanged && updated == policies { return }
      try updated.validate()
      policies = updated
      onPoliciesSaved?()
    }
  }
}

package enum SystemRoutingContext {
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
