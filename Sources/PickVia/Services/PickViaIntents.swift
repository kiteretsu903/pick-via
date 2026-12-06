import AppIntents
import Foundation

enum PickViaShortcutKind: CaseIterable, Sendable {
  case browser, mail
}

@MainActor
final class PickViaShortcutActions {
  private let listDestinations: @MainActor (PickViaShortcutKind) throws -> [PickViaShortcutDestination]
  private let dispatch: @MainActor (PickViaShortcutKind, String, URL) async throws -> Void

  init(
    destinations: @escaping @MainActor (PickViaShortcutKind) throws -> [PickViaShortcutDestination],
    open: @escaping @MainActor (PickViaShortcutKind, String, URL) async throws -> Void
  ) {
    listDestinations = destinations
    dispatch = open
  }

  func destinations(_ kind: PickViaShortcutKind) throws -> [PickViaShortcutDestination] {
    try listDestinations(kind)
  }

  func allDestinations() throws -> [PickViaShortcutDestination] {
    try PickViaShortcutKind.allCases.flatMap(destinations)
  }

  func resolveSavedDestinations(_ identifiers: [String]) throws -> [PickViaShortcutDestination] {
    let available = try allDestinations()
    // Keep the saved selection so the action can explain how to replace it.
    // A missing entity can leave Shortcuts waiting during parameter resolution.
    return identifiers.map { id in
      available.first { $0.id == id }
        ?? PickViaShortcutDestination(id: id, name: NSLocalizedString("Unavailable PickVia destination", comment: ""))
    }
  }

  func open(_ kind: PickViaShortcutKind, _ id: String, _ url: URL) async throws {
    try await dispatch(kind, id, url)
  }

  func register() {
    AppDependencyManager.shared.add(dependency: self)
  }

  static func registerUnavailable() {
    let error = PickViaShortcutFailure(message: "PickVia routing is unavailable in this test session.")
    PickViaShortcutActions(destinations: { _ in [] }, open: { _, _, _ in throw error }).register()
  }
}

struct PickViaShortcutFailure: LocalizedError {
  let message: String
  var errorDescription: String? { NSLocalizedString(message, comment: "") }
}

struct PickViaShortcutDestination: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "PickVia Destination"
  static let defaultQuery = PickViaShortcutDestinationQuery()

  let id: String
  let name: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct PickViaShortcutDestinationQuery: EntityQuery {
  @Dependency private var actions: PickViaShortcutActions

  #if PICKVIA_E2E_AUTOMATION
    func setFixtureActions(_ value: PickViaShortcutActions) { _actions.wrappedValue = value }
  #endif

  func entities(for identifiers: [String]) async throws -> [PickViaShortcutDestination] {
    try await actions.resolveSavedDestinations(identifiers)
  }

  func suggestedEntities() async throws -> [PickViaShortcutDestination] {
    try await actions.allDestinations()
  }
}

struct PickViaBrowserDestinationOptions: DynamicOptionsProvider {
  @Dependency private var actions: PickViaShortcutActions

  #if PICKVIA_E2E_AUTOMATION
    func setFixtureActions(_ value: PickViaShortcutActions) { _actions.wrappedValue = value }
  #endif

  func results() async throws -> [PickViaShortcutDestination] {
    try await actions.destinations(.browser)
  }
}

struct PickViaMailDestinationOptions: DynamicOptionsProvider {
  @Dependency private var actions: PickViaShortcutActions

  func results() async throws -> [PickViaShortcutDestination] {
    try await actions.destinations(.mail)
  }
}

struct PickViaOpenBrowserURL: AppIntent {
  static let title: LocalizedStringResource = "Open URL in Browser"
  static let description = IntentDescription("Open an HTTP or HTTPS link in a specific browser or profile.")
  static var parameterSummary: some ParameterSummary {
    Summary("Open link in \(\.$destination)") { \.$url }
  }

  @Parameter(title: "URL") var url: URL
  @Parameter(title: "Browser", optionsProvider: PickViaBrowserDestinationOptions())
  var destination: PickViaShortcutDestination
  @Dependency private var actions: PickViaShortcutActions

  #if PICKVIA_E2E_AUTOMATION
    func setFixtureActions(_ value: PickViaShortcutActions) { _actions.wrappedValue = value }
  #endif

  func perform() async throws -> some IntentResult {
    try await actions.open(.browser, destination.id, url)
    return .result()
  }
}

struct PickViaOpenMailURL: AppIntent {
  static let title: LocalizedStringResource = "Open URL in Mail App"
  static let description = IntentDescription("Open a mailto link in a specific mail app or webmail destination.")
  static var parameterSummary: some ParameterSummary {
    Summary("Open mail link in \(\.$destination)") { \.$url }
  }

  @Parameter(title: "Mail URL") var url: URL
  @Parameter(title: "Mail App", optionsProvider: PickViaMailDestinationOptions())
  var destination: PickViaShortcutDestination
  @Dependency private var actions: PickViaShortcutActions

  #if PICKVIA_E2E_AUTOMATION
    func setFixtureActions(_ value: PickViaShortcutActions) { _actions.wrappedValue = value }
  #endif

  func perform() async throws -> some IntentResult {
    try await actions.open(.mail, destination.id, url)
    return .result()
  }
}
