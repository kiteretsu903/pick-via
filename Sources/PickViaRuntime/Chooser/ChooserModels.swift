import Foundation
import PickViaCore

public enum ChooserShortcut: Equatable, Sendable {
  case number(Int)
  case letter(Character)

  private static let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")

  public var label: String {
    switch self {
    case .number(let number): String(number)
    case .letter(let letter): String(letter)
    }
  }

  public static func forVisibleIndex(_ index: Int) -> ChooserShortcut? {
    guard index >= 0 else { return nil }
    if index < 9 {
      return .number(index + 1)
    }

    let letterIndex = index - 9
    guard letters.indices.contains(letterIndex) else { return nil }
    return .letter(letters[letterIndex])
  }

  public static func parse(_ character: Character?) -> ChooserShortcut? {
    guard let character, let asciiValue = character.asciiValue else { return nil }

    switch asciiValue {
    case 48...57:
      return .number(Int(asciiValue - 48))
    case 65...90:
      return .letter(character)
    case 97...122:
      let uppercase = UnicodeScalar(asciiValue - 32)
      return .letter(Character(String(uppercase)))
    default:
      return nil
    }
  }
}

public enum ChooserRow: Equatable, Identifiable, Sendable {
  case target(RouteTarget.ID, shortcut: ChooserShortcut?)

  public var id: RouteTarget.ID { targetID }

  public var targetID: RouteTarget.ID {
    switch self {
    case .target(let id, _): id
    }
  }

  public var shortcut: ChooserShortcut? {
    switch self {
    case .target(_, let shortcut): shortcut
    }
  }
}

public enum ChooserGroup: Equatable, Identifiable, Sendable {
  case direct(browserID: RoutedApplication.ID, row: ChooserRow)
  case group(browserID: RoutedApplication.ID, rows: [ChooserRow])

  public var id: RoutedApplication.ID { browserID }

  public var browserID: RoutedApplication.ID {
    switch self {
    case .direct(let browserID, _), .group(let browserID, _): browserID
    }
  }

  public var rows: [ChooserRow] {
    switch self {
    case .direct(_, let row): [row]
    case .group(_, let rows): rows
    }
  }
}

public enum ChooserSelectionDirection: Sendable {
  case up
  case down
}

public enum ChooserKey: Equatable, Sendable {
  case up
  case down
  case returnKey
  case escape
  case shortcut(ChooserShortcut)
}

public enum ChooserAction: Equatable, Sendable {
  case select(RouteTarget.ID)
  case cancel
  case none
}

package enum ChooserControl: CaseIterable, Hashable {
  case details, copy, settings, cancel
}

public struct ChooserPresentation: Equatable, Sendable {
  public let request: RoutingRequest
  public let groups: [ChooserGroup]
  public let rows: [ChooserRow]
  public let displayURL: String?
  public private(set) var selectedIndex: Int?
  public private(set) var errorMessage: String?

  private let applications: [RoutedApplication]
  private let targets: [RouteTarget]

  public var kind: RouteKind { request.kind }

  public var heading: String {
    if request.isPreview {
      return L10n.tr(request.kind == .mail ? "Mail Chooser Preview" : "Browser Chooser Preview")
    }
    if request.kind == .file {
      return L10n.tr("Open {0} with", request.url.lastPathComponent)
    }
    return request.kind == .mail ? L10n.tr("Open email with") : L10n.tr("Open link with")
  }

  public var showsCopyAction: Bool { !request.isPreview && kind == .web }
  package var allowsDetails: Bool { !request.isPreview && kind != .file }

  package func showsPayloadActions(showingDetails: Bool) -> Bool { showsCopyAction && !showingDetails }

  package func controls(showingDetails: Bool) -> [ChooserControl] {
    if request.isPreview { return [.cancel] }
    return (allowsDetails ? [.details] : []) + (showsPayloadActions(showingDetails: showingDetails) ? [.copy] : []) + [.settings, .cancel]
  }

  package func previewURL(_ url: URL) -> String {
    switch request.kind {
    case .file: url.path(percentEncoded: false)
    case .mail: url.absoluteString
    default: Self.sanitizedDisplayURL(url)
    }
  }

  public var emptyStateMessage: String {
    if request.isPreview { return L10n.tr("No available targets to preview.") }
    return switch request.kind {
    case .web: L10n.tr("No available browser targets. Open Browser Settings to add or enable one.")
    case .mail: L10n.tr("No available mail applications. Open Mail Settings to enable or rescan one.")
    case .file: L10n.tr("No available apps for this file. Open Files in Settings to choose a destination.")
    }
  }

  public static func make(
    request: RoutingRequest,
    applications: [RoutedApplication],
    targets: [RouteTarget],
    error: LaunchFailure? = nil,
    preservingSelection targetID: RouteTarget.ID? = nil,
    assignedKeys: [RouteTarget.ID: String] = [:]
  ) -> ChooserPresentation {
    let availableApplications = applications.filter {
      $0.supports(request.kind) && $0.isAvailable(for: request.kind)
    }
    let applicationIDs = Set(availableApplications.map(\.id))
    let indexedTargets = targets.enumerated().filter { _, target in
      target.routeKind == request.kind
        && target.isEnabled
        && target.availability == .available
        && applicationIDs.contains(target.applicationID)
    }

    let sortedTargets = indexedTargets.sorted { left, right in
      if left.element.sortOrder == right.element.sortOrder {
        return left.offset < right.offset
      }
      return left.element.sortOrder < right.element.sortOrder
    }.map(\.element)
    let visibleIDs = Set(sortedTargets.map(\.id))
    let shortcuts = assignedKeys.filter { visibleIDs.contains($0.key) }
      .compactMapValues { ChooserShortcut.parse($0.count == 1 ? $0.first : nil) }
    let reservedLabels = Set(shortcuts.values.map(\.label))

    var shortcutIndex = 0
    var groups: [ChooserGroup] = []
    var rows: [ChooserRow] = []
    var seenApplications = Set<RoutedApplication.ID>()
    let orderedApplications: [RoutedApplication]
    if request.kind == .web {
      let activeApplicationIDs = Set(sortedTargets.map(\.applicationID))
      orderedApplications = availableApplications.filter {
        activeApplicationIDs.contains($0.id) && seenApplications.insert($0.id).inserted
      }
    } else {
      orderedApplications = sortedTargets.compactMap { target -> RoutedApplication? in
        guard seenApplications.insert(target.applicationID).inserted else { return nil }
        return availableApplications.first { $0.id == target.applicationID }
      }
    }

    for application in orderedApplications {
      let applicationTargets = sortedTargets.filter { $0.applicationID == application.id }
      guard !applicationTargets.isEmpty else { continue }
      assert(
        request.kind != .mail || applicationTargets.count == 1,
        "Mail targets must be presented as direct application rows."
      )

      let applicationRows = applicationTargets.map { target -> ChooserRow in
        let automatic = ChooserShortcut.forVisibleIndex(shortcutIndex)
        let shortcut = shortcuts[target.id] ?? automatic.flatMap {
          reservedLabels.contains($0.label) ? nil : $0
        }
        shortcutIndex += 1
        let row = ChooserRow.target(target.id, shortcut: shortcut)
        rows.append(row)
        return row
      }

      if applicationRows.count == 1, let row = applicationRows.first {
        groups.append(.direct(browserID: application.id, row: row))
      } else {
        groups.append(.group(browserID: application.id, rows: applicationRows))
      }
    }

    let selectedIndex = targetID.flatMap { selectedID in
      rows.firstIndex { $0.targetID == selectedID }
    }

    return ChooserPresentation(
      request: request,
      groups: groups,
      rows: rows,
      displayURL: request.kind == .web && !request.isPreview ? sanitizedDisplayURL(request.url) : nil,
      selectedIndex: selectedIndex,
      errorMessage: error?.message,
      applications: availableApplications,
      targets: sortedTargets
    )
  }

  public mutating func moveSelection(_ direction: ChooserSelectionDirection) {
    guard !rows.isEmpty else {
      selectedIndex = nil
      return
    }

    guard let current = selectedIndex else {
      selectedIndex =
        switch direction {
        case .up: rows.count - 1
        case .down: 0
        }
      return
    }

    switch direction {
    case .up:
      selectedIndex = (current - 1 + rows.count) % rows.count
    case .down:
      selectedIndex = (current + 1) % rows.count
    }
  }

  mutating func highlightRow(at index: Int?) {
    selectedIndex = index.flatMap { rows.indices.contains($0) ? $0 : nil }
  }

  public func handle(_ key: ChooserKey) -> ChooserAction {
    switch key {
    case .up, .down:
      return .none
    case .returnKey:
      guard let selectedIndex, rows.indices.contains(selectedIndex) else { return .none }
      return .select(rows[selectedIndex].targetID)
    case .escape:
      return .cancel
    case .shortcut(let shortcut):
      guard let row = rows.first(where: { $0.shortcut == shortcut }) else { return .none }
      return .select(row.targetID)
    }
  }

  public mutating func setError(_ failure: LaunchFailure?) {
    errorMessage = failure?.message
  }

  public func application(for applicationID: RoutedApplication.ID) -> RoutedApplication? {
    applications.first { $0.id == applicationID }
  }

  package func distinctLabels(styles: [RouteTarget.ID: PickerTargetStyle] = [:]) -> [RouteTarget.ID: String] {
    Self.distinctLabels(applications: applications, targets: targets, styles: styles)
  }

  package static func label(for target: RouteTarget, applicationName: String, style: PickerTargetStyle?) -> String {
    switch (target.capability, style?.name) {
    case (.file, .some(let name)):
      return name
    default:
      return target.localizedLabel(applicationName: applicationName)
    }
  }

  package static func distinctLabels(applications: [RoutedApplication], targets: [RouteTarget],
    styles: [RouteTarget.ID: PickerTargetStyle] = [:]) -> [RouteTarget.ID: String] {
    let appNames = Dictionary(uniqueKeysWithValues: applications.map { ($0.id, $0.displayName) })
    let byLabel = Dictionary(grouping: targets) {
      label(for: $0, applicationName: appNames[$0.applicationID] ?? $0.label, style: styles[$0.id])
    }
    var reserved = Set(byLabel.keys)
    var labels: [RouteTarget.ID: String] = [:]
    for label in byLabel.keys.sorted() {
      guard let duplicates = byLabel[label], duplicates.count > 1 else { continue }
      let byAppName = Dictionary(grouping: duplicates) { appNames[$0.applicationID] ?? "" }
      let byProfile = Dictionary(grouping: duplicates) { $0.browserOptions?.profileDisplayName ?? "" }
      let qualifiers = duplicates.map { target -> String in
        if let name = appNames[target.applicationID], name != label, byAppName[name]?.count == 1 {
          return name
        }
        if let name = target.browserOptions?.profileDisplayName, !name.isEmpty,
          name != label, byProfile[name]?.count == 1
        {
          return name
        }
        return ""
      }
      let useQualifiers = !qualifiers.contains("") && Set(qualifiers).count == duplicates.count
      for (index, target) in duplicates.enumerated() {
        let qualifier = useQualifiers ? qualifiers[index] : String(index + 1)
        var candidate = L10n.tr("{0} ({1})", label, qualifier)
        var number = index + 1
        while !reserved.insert(candidate).inserted {
          candidate = L10n.tr("{0} ({1})", label, String(number))
          number += 1
        }
        labels[target.id] = candidate
      }
    }
    return labels
  }

  public func target(for row: ChooserRow) -> RouteTarget? {
    targets.first { $0.id == row.targetID }
  }

  private static func sanitizedDisplayURL(_ url: URL) -> String {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      return L10n.tr("Web link")
    }
    components.user = nil
    components.password = nil
    return components.string ?? L10n.tr("Web link")
  }
}
