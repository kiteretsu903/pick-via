import AppKit
import CoreServices
import Observation
import PickViaCore

public struct AddFileHandlersResult: Equatable, Sendable {
  public let addedHandlers: [FileHandler]
  public let failedDefaultMatches: [FileMatch]

  public init(addedHandlers: [FileHandler], failedDefaultMatches: [FileMatch] = []) {
    self.addedHandlers = addedHandlers
    self.failedDefaultMatches = failedDefaultMatches
  }
}

@MainActor
@Observable
public final class RoutingPolicySettings {
  public private(set) var policies = RoutingPolicies()
  public private(set) var couldNotLoad = false
  private var inFlightFileDefaultUpdates = 0
  package var isUpdatingFileDefault: Bool { inFlightFileDefaultUpdates > 0 }
  package private(set) var fileDefaultStatusRevision: UInt64 = 0
  private let store: RoutingPolicyStore?
  public let fileCatalog: FileCatalog
  public let fileDefaultHandler: any FileDefaultHandlerServicing
  package var onPoliciesSaved: (@MainActor () -> Void)?

  public init(
    store: RoutingPolicyStore? = nil,
    fileCatalog: FileCatalog = FileCatalog(),
    fileDefaultHandler: (any FileDefaultHandlerServicing)? = nil
  ) {
    self.store = store
    self.fileCatalog = fileCatalog
    #if PICKVIA_E2E_AUTOMATION
      self.fileDefaultHandler = fileDefaultHandler ?? E2EFileDefaultHandlerService()
    #else
      self.fileDefaultHandler = fileDefaultHandler ?? MacOSFileDefaultHandlerService()
    #endif
    do { if let store { policies = try store.load() } }
    catch { couldNotLoad = true }
  }

  package func reloadFromStore() {
    guard let store else { return }
    if let loaded = try? store.load() {
      policies = loaded
      couldNotLoad = false
      fileDefaultStatusRevision &+= 1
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

  package func siblingFileHandlers(sharingContentTypeWith handler: FileHandler) -> [FileHandler] {
    guard let match = handler.matches.first else { return [] }
    return fileHandlers.filter { candidate in
      candidate.id != handler.id && self.handler(candidate, sharesContentTypeWith: match)
    }
  }

  /// Creates one independent `FileHandler` per new extension, enabling only its previous/current
  /// non-PickVia system default app, and optionally sets PickVia as the system default while
  /// recording the previous default before changing Launch Services.
  package func addFileHandlers(
    for matches: [FileMatch],
    setPickViaAsDefault: Bool
  ) async throws -> AddFileHandlersResult {
    let existing = Set(fileHandlers.flatMap(\.matches))
    var seen: Set<FileMatch> = []
    let uniqueNewMatches = matches.filter { !existing.contains($0) && seen.insert($0).inserted }
    guard !uniqueNewMatches.isEmpty else {
      throw RoutingPolicyError.invalidFileHandler
    }

    struct PendingDefaultClaim {
      let representativeMatch: FileMatch
      var entries: [(handlerID: FileHandler.ID, match: FileMatch)]
      var siblingOriginals: [FileHandler.ID: FileDefaultApplication?]
    }

    var existingHandlersSnapshot = fileHandlers
    var preExistingUpdated = false
    var newHandlers: [FileHandler] = []
    var pendingClaims: [PendingDefaultClaim] = []
    var pendingClaimIndexByType: [String: Int] = [:]

    for match in uniqueNewMatches {
      let currentStatus = fileDefaultHandler.status(for: match)
      var initialChoices: [FileApplicationChoice] = []
      var previousDefault: FileDefaultApplication?

      switch currentStatus {
      case .isPickVia:
        // PickVia is already default: inherit the recorded previous default if a configured sibling
        // sharing the same macOS UTType already recorded one; otherwise start with 0 enabled apps.
        if let siblingPrevious = (existingHandlersSnapshot + newHandlers)
          .first(where: {
            $0.previousDefaultApplication != nil && self.handler($0, sharesContentTypeWith: match)
          })?
          .previousDefaultApplication,
          let validApp = resolvedApplication(for: siblingPrevious)
        {
          initialChoices = [FileApplicationChoice(bundleIdentifier: validApp.id, isIncluded: true)]
          previousDefault = siblingPrevious
        }
      case .otherApp(let app):
        if let validApp = resolvedApplication(for: app) {
          initialChoices = [FileApplicationChoice(bundleIdentifier: validApp.id, isIncluded: true)]
          previousDefault = app
        }
      case .unknown:
        if let discoveredDefault = fileCatalog.defaultApplication(for: match) {
          initialChoices = [FileApplicationChoice(bundleIdentifier: discoveredDefault.id, isIncluded: true)]
          previousDefault = FileDefaultApplication(
            bundleIdentifier: discoveredDefault.id,
            applicationPath: discoveredDefault.applicationURL.path,
            displayName: discoveredDefault.displayName
          )
        }
      }

      let recordedPrevious = (currentStatus == .isPickVia || setPickViaAsDefault) ? previousDefault : nil
      let handler = FileHandler(
        name: match.title,
        matches: [match],
        applications: initialChoices,
        previousDefaultApplication: recordedPrevious
      )
      newHandlers.append(handler)

      if setPickViaAsDefault && currentStatus != .isPickVia {
        if let typeID = match.contentType?.identifier,
          let existingIndex = pendingClaimIndexByType[typeID]
        {
          pendingClaims[existingIndex].entries.append((handler.id, match))
        } else {
          var siblingOriginals: [FileHandler.ID: FileDefaultApplication?] = [:]
          if let previousDefault {
            for index in existingHandlersSnapshot.indices
            where existingHandlersSnapshot[index].previousDefaultApplication == nil
              && self.handler(existingHandlersSnapshot[index], sharesContentTypeWith: match)
            {
              siblingOriginals[existingHandlersSnapshot[index].id] = nil
              existingHandlersSnapshot[index].previousDefaultApplication = previousDefault
              preExistingUpdated = true
            }
          }
          let claimIndex = pendingClaims.count
          pendingClaims.append(
            PendingDefaultClaim(
              representativeMatch: match,
              entries: [(handler.id, match)],
              siblingOriginals: siblingOriginals
            )
          )
          if let typeID = match.contentType?.identifier {
            pendingClaimIndexByType[typeID] = claimIndex
          }
        }
      }
    }

    try saveFileHandlers((preExistingUpdated ? existingHandlersSnapshot : fileHandlers) + newHandlers)

    var failedDefaultMatches: [FileMatch] = []
    if !pendingClaims.isEmpty {
      await withFileDefaultUpdate {
        var failedHandlerIDs: Set<FileHandler.ID> = []
        var siblingRollbacks: [FileHandler.ID: FileDefaultApplication?] = [:]
        var didChangeSystemDefault = false

        for claim in pendingClaims {
          do {
            try await fileDefaultHandler.setPickViaAsDefault(for: claim.representativeMatch)
            didChangeSystemDefault = true
          } catch {
            for entry in claim.entries {
              failedDefaultMatches.append(entry.match)
              failedHandlerIDs.insert(entry.handlerID)
            }
            for (siblingID, original) in claim.siblingOriginals {
              siblingRollbacks[siblingID] = original
            }
          }
        }

        if didChangeSystemDefault {
          fileDefaultStatusRevision &+= 1
        }

        if !failedHandlerIDs.isEmpty || !siblingRollbacks.isEmpty {
          var updatedHandlers = fileHandlers
          for index in updatedHandlers.indices {
            let id = updatedHandlers[index].id
            if failedHandlerIDs.contains(id) {
              updatedHandlers[index].previousDefaultApplication = nil
            } else if let original = siblingRollbacks[id] {
              updatedHandlers[index].previousDefaultApplication = original
            }
          }
          try? saveFileHandlers(updatedHandlers)
          for index in newHandlers.indices where failedHandlerIDs.contains(newHandlers[index].id) {
            newHandlers[index].previousDefaultApplication = nil
          }
        }
      }
    }

    return AddFileHandlersResult(addedHandlers: newHandlers, failedDefaultMatches: failedDefaultMatches)
  }

  package func setPickViaAsDefault(for handlerID: FileHandler.ID) async throws {
    guard let handler = fileHandlers.first(where: { $0.id == handlerID }),
      let match = handler.matches.first
    else { return }

    let currentStatus = fileDefaultHandler.status(for: match)
    if currentStatus == .isPickVia { return }

    try await withFileDefaultUpdate {
      var originalPreviousByID: [FileHandler.ID: FileDefaultApplication?] = [:]
      if let captured = currentNonPickViaDefaultApplication(for: match, status: currentStatus) {
        var updatedHandlers = fileHandlers
        var didModify = false
        for index in updatedHandlers.indices {
          let candidate = updatedHandlers[index]
          let isTarget = candidate.id == handlerID
          let isSibling = !isTarget && self.handler(candidate, sharesContentTypeWith: match)
          let isUnrecordedSibling = isSibling && candidate.previousDefaultApplication == nil
          if isTarget || isUnrecordedSibling {
            originalPreviousByID[candidate.id] = candidate.previousDefaultApplication
            updatedHandlers[index].previousDefaultApplication = captured.defaultApp
            didModify = true
          }
          if isTarget || isSibling {
            if seedDefaultAppIfEmpty(captured.resolvedApp, into: &updatedHandlers[index]) {
              didModify = true
            }
          }
        }
        if didModify {
          try saveFileHandlers(updatedHandlers)
        }
      }

      do {
        try await fileDefaultHandler.setPickViaAsDefault(for: match)
        fileDefaultStatusRevision &+= 1
      } catch {
        if !originalPreviousByID.isEmpty {
          var updatedHandlers = fileHandlers
          var didRestore = false
          for index in updatedHandlers.indices {
            if let original = originalPreviousByID[updatedHandlers[index].id] {
              updatedHandlers[index].previousDefaultApplication = original
              didRestore = true
            }
          }
          if didRestore {
            try? saveFileHandlers(updatedHandlers)
          }
        }
        throw error
      }
    }
  }

  package func setPickViaAsDefaultForAllNonDefaultHandlers() async throws -> [FileMatch] {
    struct PendingClaim {
      let representativeMatch: FileMatch
      var entries: [(handlerID: FileHandler.ID, match: FileMatch, originalPrevious: FileDefaultApplication?, didUpdatePrevious: Bool)]
      var siblingOriginals: [FileHandler.ID: FileDefaultApplication?]
    }

    let initialHandlers = fileHandlers
    var updatedHandlers = initialHandlers
    var pendingClaims: [PendingClaim] = []
    var pendingClaimIndexByType: [String: Int] = [:]
    var recordedTargetIDs: Set<FileHandler.ID> = []
    var didModifyHandlers = false

    for index in updatedHandlers.indices {
      let original = initialHandlers[index]
      guard let match = original.matches.first else { continue }
      let status = fileDefaultHandler.status(for: match)
      guard status != .isPickVia else { continue }

      let captured = currentNonPickViaDefaultApplication(for: match, status: status)
      let didUpdatePrevious = captured != nil
      if let captured {
        updatedHandlers[index].previousDefaultApplication = captured.defaultApp
        didModifyHandlers = true
        if seedDefaultAppIfEmpty(captured.resolvedApp, into: &updatedHandlers[index]) {
          didModifyHandlers = true
        }
      }
      recordedTargetIDs.insert(original.id)

      if let typeID = match.contentType?.identifier,
        let existingIndex = pendingClaimIndexByType[typeID]
      {
        pendingClaims[existingIndex].entries.append(
          (original.id, match, original.previousDefaultApplication, didUpdatePrevious)
        )
        pendingClaims[existingIndex].siblingOriginals.removeValue(forKey: original.id)
      } else {
        var siblingOriginals: [FileHandler.ID: FileDefaultApplication?] = [:]
        if let captured {
          for siblingIndex in updatedHandlers.indices {
            let siblingOriginal = initialHandlers[siblingIndex]
            guard siblingOriginal.id != original.id,
              !recordedTargetIDs.contains(siblingOriginal.id),
              self.handler(siblingOriginal, sharesContentTypeWith: match)
            else { continue }
            if updatedHandlers[siblingIndex].previousDefaultApplication == nil {
              siblingOriginals[siblingOriginal.id] = siblingOriginal.previousDefaultApplication
              updatedHandlers[siblingIndex].previousDefaultApplication = captured.defaultApp
              didModifyHandlers = true
            }
            if seedDefaultAppIfEmpty(captured.resolvedApp, into: &updatedHandlers[siblingIndex]) {
              didModifyHandlers = true
            }
          }
        }
        let claimIndex = pendingClaims.count
        pendingClaims.append(
          PendingClaim(
            representativeMatch: match,
            entries: [(original.id, match, original.previousDefaultApplication, didUpdatePrevious)],
            siblingOriginals: siblingOriginals
          )
        )
        if let typeID = match.contentType?.identifier {
          pendingClaimIndexByType[typeID] = claimIndex
        }
      }
    }

    guard !pendingClaims.isEmpty else { return [] }

    if didModifyHandlers {
      try saveFileHandlers(updatedHandlers)
    }

    return await withFileDefaultUpdate {
      var failedDefaultMatches: [FileMatch] = []
      var previousRollbacks: [FileHandler.ID: FileDefaultApplication?] = [:]
      var didChangeSystemDefault = false

      for claim in pendingClaims {
        do {
          try await fileDefaultHandler.setPickViaAsDefault(for: claim.representativeMatch)
          didChangeSystemDefault = true
        } catch {
          for entry in claim.entries {
            failedDefaultMatches.append(entry.match)
            if entry.didUpdatePrevious {
              previousRollbacks[entry.handlerID] = entry.originalPrevious
            }
          }
          for (siblingID, original) in claim.siblingOriginals {
            if !previousRollbacks.keys.contains(siblingID) {
              previousRollbacks[siblingID] = original
            }
          }
        }
      }

      if didChangeSystemDefault {
        fileDefaultStatusRevision &+= 1
      }

      if !previousRollbacks.isEmpty {
        var latestHandlers = fileHandlers
        var didRestore = false
        for index in latestHandlers.indices {
          if let original = previousRollbacks[latestHandlers[index].id] {
            latestHandlers[index].previousDefaultApplication = original
            didRestore = true
          }
        }
        if didRestore {
          try? saveFileHandlers(latestHandlers)
        }
      }

      return failedDefaultMatches
    }
  }

  package func restorePreviousDefault(for handlerID: FileHandler.ID) async throws {
    guard let handler = fileHandlers.first(where: { $0.id == handlerID }),
      let match = handler.matches.first,
      let previous = handler.previousDefaultApplication,
      let appURL = resolvedApplicationURL(for: previous)
    else {
      throw FileDefaultHandlerError.invalidApplicationURL
    }

    try await withFileDefaultUpdate {
      try await fileDefaultHandler.setDefaultApplication(at: appURL, for: match)
      fileDefaultStatusRevision &+= 1
      try clearPreviousDefaultForContentType(matching: match, primaryHandlerID: handlerID)
    }
  }

  package func setSystemDefaultApplication(_ app: RoutedApplication, for handlerID: FileHandler.ID) async throws {
    guard let handler = fileHandlers.first(where: { $0.id == handlerID }),
      let match = handler.matches.first
    else { return }

    try await withFileDefaultUpdate {
      try await fileDefaultHandler.setDefaultApplication(at: app.applicationURL, for: match)
      fileDefaultStatusRevision &+= 1
      try clearPreviousDefaultForContentType(matching: match, primaryHandlerID: handlerID)
    }
  }

  package func removeFileHandler(id: FileHandler.ID, restorePreviousDefault: Bool) async throws {
    guard let handler = fileHandlers.first(where: { $0.id == id }) else { return }
    if restorePreviousDefault,
      let match = handler.matches.first,
      let previous = handler.previousDefaultApplication
    {
      guard let appURL = resolvedApplicationURL(for: previous) else {
        throw FileDefaultHandlerError.invalidApplicationURL
      }
      try await withFileDefaultUpdate {
        try await fileDefaultHandler.setDefaultApplication(at: appURL, for: match)
        fileDefaultStatusRevision &+= 1
        var updatedHandlers = fileHandlers.filter { $0.id != id }
        for index in updatedHandlers.indices
        where updatedHandlers[index].previousDefaultApplication != nil
          && self.handler(updatedHandlers[index], sharesContentTypeWith: match)
        {
          updatedHandlers[index].previousDefaultApplication = nil
        }
        try saveFileHandlers(updatedHandlers)
      }
      return
    }
    try saveFileHandlers(fileHandlers.filter { $0.id != id })
  }

  private func withFileDefaultUpdate<T>(_ operation: () async throws -> T) async rethrows -> T {
    inFlightFileDefaultUpdates += 1
    defer { inFlightFileDefaultUpdates -= 1 }
    return try await operation()
  }

  private func sharesContentType(_ lhs: FileMatch, with rhs: FileMatch) -> Bool {
    if lhs == rhs { return true }
    guard let lhsType = lhs.contentType, let rhsType = rhs.contentType else { return false }
    return lhsType == rhsType
  }

  private func handler(_ handler: FileHandler, sharesContentTypeWith match: FileMatch) -> Bool {
    handler.matches.contains { sharesContentType($0, with: match) }
  }

  private func clearPreviousDefaultForContentType(
    matching match: FileMatch,
    primaryHandlerID: FileHandler.ID
  ) throws {
    var updatedHandlers = fileHandlers
    var didChange = false
    for index in updatedHandlers.indices {
      guard updatedHandlers[index].previousDefaultApplication != nil else { continue }
      if updatedHandlers[index].id == primaryHandlerID
        || handler(updatedHandlers[index], sharesContentTypeWith: match)
      {
        updatedHandlers[index].previousDefaultApplication = nil
        didChange = true
      }
    }
    if didChange {
      try saveFileHandlers(updatedHandlers)
    }
  }

  package func resolvedApplicationURL(for defaultApp: FileDefaultApplication) -> URL? {
    resolvedApplication(for: defaultApp)?.applicationURL
  }

  private func resolvedApplication(for defaultApp: FileDefaultApplication) -> RoutedApplication? {
    let recorded = URL(filePath: defaultApp.applicationPath)
    if let app = fileCatalog.application(at: recorded), app.id == defaultApp.bundleIdentifier {
      return app
    }
    return fileCatalog.applicationURL(forBundleIdentifier: defaultApp.bundleIdentifier)
      .flatMap { fileCatalog.application(at: $0) }
      .flatMap { $0.id == defaultApp.bundleIdentifier ? $0 : nil }
  }

  private func currentNonPickViaDefaultApplication(
    for match: FileMatch,
    status: FileDefaultStatus
  ) -> (defaultApp: FileDefaultApplication, resolvedApp: RoutedApplication)? {
    switch status {
    case .otherApp(let currentApp):
      guard let validApp = resolvedApplication(for: currentApp) else { return nil }
      return (currentApp, validApp)
    case .unknown:
      guard let discovered = fileCatalog.defaultApplication(for: match) else { return nil }
      let defaultApp = FileDefaultApplication(
        bundleIdentifier: discovered.id,
        applicationPath: discovered.applicationURL.path,
        displayName: discovered.displayName
      )
      return (defaultApp, discovered)
    case .isPickVia:
      return nil
    }
  }

  private func seedDefaultAppIfEmpty(_ app: RoutedApplication, into handler: inout FileHandler) -> Bool {
    guard !handler.applications.contains(where: \.isIncluded) else { return false }
    if let index = handler.applications.firstIndex(where: { $0.id == app.id }) {
      handler.applications[index].isIncluded = true
    } else {
      handler.applications.append(FileApplicationChoice(bundleIdentifier: app.id, isIncluded: true))
    }
    return true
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
