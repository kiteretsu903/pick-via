import AppKit
@preconcurrency import ApplicationServices
import Foundation
import OSLog

/// Safari's Accessibility identifiers are an observed implementation detail rather than
/// a public profile API. Unrecognized menu or toolbar layouts are rejected.
public struct SafariProfileMenuItem: Codable, Equatable, Sendable {
  public let identifier: String
  public let name: String

  public init?(identifier: String) {
    guard let component = Self.profileComponent(in: identifier) else { return nil }
    let decoded = component.removingPercentEncoding ?? component
    guard !decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    self.identifier = identifier
    self.name = decoded
  }

  private static func profileComponent(in identifier: String) -> String? {
    let parts = identifier.components(separatedBy: "?isDefaultProfile=")
    guard parts.count == 2,
      parts[1] == "true" || parts[1] == "false",
      parts[0].hasPrefix("New"),
      parts[0].hasSuffix("Window")
    else { return nil }
    return String(parts[0].dropFirst(3).dropLast(6))
  }

  public static func unique(_ identifiers: [String]) throws -> [SafariProfileMenuItem] {
    let items = identifiers.compactMap(Self.init(identifier:))
    guard !items.isEmpty,
      Set(items.map(\.identifier)).count == items.count,
      Set(items.map(\.name)).count == items.count
    else { throw SafariProfileError.ambiguousMenu }
    return items
  }

  public func matchesWindowProfile(identifier: String) -> Bool {
    let prefix = "TabGroupPickerButton?Profile="
    guard identifier.hasPrefix(prefix),
      let suffix = identifier.range(of: "&Icon=", options: .backwards),
      let expected = Self.profileComponent(in: self.identifier)
    else { return false }
    let start = identifier.index(identifier.startIndex, offsetBy: prefix.count)
    return String(identifier[start..<suffix.lowerBound]) == expected
  }
}

private final class SendableUserDefaults: @unchecked Sendable {
  let defaults: UserDefaults
  init(_ defaults: UserDefaults) { self.defaults = defaults }
}

public struct SafariProfilePreferences: Sendable {
  public static let enabledKey = "safariProfilesEnabled"
  public static let cacheKey = "safariProfileMenuIdentifiers"

  private let readBool: @Sendable (String) -> Bool
  private let writeBool: @Sendable (Bool, String) -> Void
  private let readStrings: @Sendable (String) -> [String]?
  private let writeStrings: @Sendable ([String], String) -> Void
  private let isAccessibilityTrusted: @Sendable () -> Bool

  public init(
    readBool: @escaping @Sendable (String) -> Bool,
    writeBool: @escaping @Sendable (Bool, String) -> Void,
    readStrings: @escaping @Sendable (String) -> [String]?,
    writeStrings: @escaping @Sendable ([String], String) -> Void,
    isAccessibilityTrusted: @escaping @Sendable () -> Bool = {
      MacOSControlPermission.isSafariAccessibilityTrusted()
    }
  ) {
    self.readBool = readBool
    self.writeBool = writeBool
    self.readStrings = readStrings
    self.writeStrings = writeStrings
    self.isAccessibilityTrusted = isAccessibilityTrusted
  }

  public init(
    defaults: UserDefaults = .standard,
    isAccessibilityTrusted: @escaping @Sendable () -> Bool = {
      MacOSControlPermission.isSafariAccessibilityTrusted()
    }
  ) {
    let box = SendableUserDefaults(defaults)
    self.init(
      readBool: { box.defaults.bool(forKey: $0) },
      writeBool: { box.defaults.set($0, forKey: $1) },
      readStrings: { box.defaults.stringArray(forKey: $0) },
      writeStrings: { box.defaults.set($0, forKey: $1) },
      isAccessibilityTrusted: isAccessibilityTrusted
    )
  }

  public var isEnabled: Bool { readBool(Self.enabledKey) }
  public var hasAccessibilityAccess: Bool { isAccessibilityTrusted() }

  public func setEnabled(_ enabled: Bool) {
    writeBool(enabled, Self.enabledKey)
  }

  public func save(_ items: [SafariProfileMenuItem]) {
    writeStrings(items.map(\.identifier), Self.cacheKey)
  }

  public var discoveredProfiles: [DiscoveredProfile] {
    guard isEnabled,
      isAccessibilityTrusted(),
      let identifiers = readStrings(Self.cacheKey),
      let items = try? SafariProfileMenuItem.unique(identifiers)
    else { return [] }
    return items.map {
      DiscoveredProfile(identifier: $0.identifier, displayName: $0.name, directoryURL: nil)
    }
  }
}

public enum MacOSControlPermission {
  public enum Era: Equatable, Sendable {
    case accessibility
    case deviceControlAndDataAccess
    case systemAndAppProtectionOverride
  }

  public static let safariBundleIdentifier = "com.apple.Safari"

  public static var currentEra: Era {
    era(for: ProcessInfo.processInfo.operatingSystemVersion)
  }

  public static func era(for version: OperatingSystemVersion) -> Era {
    if version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 3) {
      return .systemAndAppProtectionOverride
    }
    if version.majorVersion == 27 {
      return .deviceControlAndDataAccess
    }
    return .accessibility
  }

  public static var name: String {
    name(for: ProcessInfo.processInfo.operatingSystemVersion)
  }

  public static func name(for version: OperatingSystemVersion) -> String {
    name(for: era(for: version))
  }

  public static func name(for era: Era) -> String {
    switch era {
    case .accessibility:
      "Accessibility"
    case .deviceControlAndDataAccess:
      "Device Control and Data Access"
    case .systemAndAppProtectionOverride:
      "System & App Protection Override"
    }
  }

  /// Checks whether the current process is trusted to control Safari specifically.
  /// On macOS 27.3+, bare `AXIsProcessTrusted()` returns true if *any* app is allowed,
  /// so target Safari explicitly via `kAXTrustedCheckOptionTargetBundleIdentifier`.
  public static func isSafariAccessibilityTrusted() -> Bool {
    if #available(macOS 27.3, *) {
      let options: CFDictionary = [
        kAXTrustedCheckOptionTargetBundleIdentifier as String: safariBundleIdentifier
      ] as CFDictionary
      return AXIsProcessTrustedWithOptions(options)
    }
    return AXIsProcessTrusted()
  }

  /// Requests macOS Accessibility trust scoped to Safari on macOS 27.3+ (or standard prompt on older macOS).
  /// Callers should also open `Privacy_Accessibility` in System Settings because macOS 27.3
  /// may not show a modal prompt on a fresh app.
  @discardableResult
  public static func requestSafariAccessibilityPrompt() -> Bool {
    if #available(macOS 27.3, *) {
      let options: CFDictionary = [
        kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true,
        kAXTrustedCheckOptionTargetBundleIdentifier as String: safariBundleIdentifier,
      ] as CFDictionary
      return AXIsProcessTrustedWithOptions(options)
    }
    let options: CFDictionary = [
      kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
    ] as CFDictionary
    return AXIsProcessTrustedWithOptions(options)
  }
}

public enum SafariProfileError: LocalizedError, Equatable, Sendable {
  case disabled
  case accessibilityRequired
  case launchTimedOut
  case menuUnavailable
  case ambiguousMenu
  case windowNotVerified
  case deliveryUnconfirmed
  case busy

  public var errorDescription: String? { userMessage }

  public var userMessage: String {
    switch self {
    case .disabled:
      "Enable Safari profiles in PickVia’s Browser settings first."
    case .accessibilityRequired:
      Self.accessibilityRequiredMessage(for: ProcessInfo.processInfo.operatingSystemVersion)
    case .launchTimedOut:
      "Safari took too long to start. Open Safari and try again."
    case .menuUnavailable:
      "Couldn’t read Safari profiles. Try again once Safari is ready."
    case .ambiguousMenu:
      "Safari’s profile menu could not be identified uniquely. Refresh profiles in Browser settings. No link was opened."
    case .windowNotVerified:
      "The new Safari profile window could not be verified. No link was sent to another window."
    case .deliveryUnconfirmed:
      "Check the Safari profile window for the link before opening it again."
    case .busy:
      "Another Safari profile operation is in progress. Please retry."
    }
  }

  static func accessibilityRequiredMessage(for version: OperatingSystemVersion) -> String {
    let era = MacOSControlPermission.era(for: version)
    let pane = L10n.systemLabel(MacOSControlPermission.name(for: era))
    return era == .systemAndAppProtectionOverride
      ? L10n.tr("In {0}, allow PickVia to control Safari, then refresh Safari profiles.", pane)
      : L10n.tr("In {0}, turn on PickVia, then refresh Safari profiles.", pane)
  }
}

public protocol SafariProfileRouting: Sendable {
  func refresh() async throws -> [SafariProfileMenuItem]
  func refreshIfRunning() async throws -> [SafariProfileMenuItem]?
  func open(url: URL, applicationURL: URL, menuIdentifier: String) async throws -> Int32
}

extension SafariProfileRouting {
  public func refreshIfRunning() async throws -> [SafariProfileMenuItem]? { nil }
}

@MainActor
public final class SafariProfileRouter: SafariProfileRouting {
  public static let shared = SafariProfileRouter()

  private static let safariBundleIdentifier = MacOSControlPermission.safariBundleIdentifier
  private let preferences: SafariProfilePreferences
  private let isAccessibilityTrusted: @Sendable () -> Bool
  private let logger = Logger(subsystem: "dev.bozhenpeng.PickVia", category: "SafariProfiles")
  private var isBusy = false

  init(
    preferences: SafariProfilePreferences = SafariProfilePreferences(),
    isAccessibilityTrusted: @escaping @Sendable () -> Bool = {
      MacOSControlPermission.isSafariAccessibilityTrusted()
    }
  ) {
    self.preferences = preferences
    self.isAccessibilityTrusted = isAccessibilityTrusted
  }

  public func refresh() async throws -> [SafariProfileMenuItem] {
    guard !isBusy else { throw SafariProfileError.busy }
    isBusy = true
    defer { isBusy = false }

    guard isAccessibilityTrusted() else { throw SafariProfileError.accessibilityRequired }
    guard let applicationURL = NSWorkspace.shared.urlForApplication(
      withBundleIdentifier: Self.safariBundleIdentifier)
    else { throw SafariProfileError.windowNotVerified }

    let app = try await runningSafari(at: applicationURL)
    return try await readProfiles(from: app)
  }

  public func refreshIfRunning() async throws -> [SafariProfileMenuItem]? {
    guard !isBusy else { return nil }
    guard isAccessibilityTrusted() else { return nil }
    guard let applicationURL = NSWorkspace.shared.urlForApplication(
      withBundleIdentifier: Self.safariBundleIdentifier),
      let app = try alreadyRunningSafari(at: applicationURL)
    else { return nil }

    isBusy = true
    defer { isBusy = false }
    return try await readProfiles(from: app)
  }

  private func readProfiles(from app: NSRunningApplication) async throws -> [SafariProfileMenuItem] {
    let ax = try await Self.accessibilityApplication(for: app)
    let menuItems = try await profileMenu(in: ax)
    let identifiers = menuItems.compactMap { string($0, kAXIdentifierAttribute) }
    return try SafariProfileMenuItem.unique(identifiers)
  }

  public func open(url: URL, applicationURL: URL, menuIdentifier: String) async throws -> Int32 {
    guard !isBusy else { throw SafariProfileError.busy }
    isBusy = true
    defer { isBusy = false }

    guard preferences.isEnabled else { throw SafariProfileError.disabled }
    guard isAccessibilityTrusted() else { throw SafariProfileError.accessibilityRequired }
    guard let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      url.host?.isEmpty == false,
      let profile = SafariProfileMenuItem(identifier: menuIdentifier)
    else { throw SafariProfileError.ambiguousMenu }

    let app = try await runningSafari(at: applicationURL)
    let ax = try await Self.accessibilityApplication(for: app)

    let menu = try await profileMenu(in: ax)
    _ = try SafariProfileMenuItem.unique(menu.compactMap { string($0, kAXIdentifierAttribute) })
    let matches = menu.filter { string($0, kAXIdentifierAttribute) == menuIdentifier }
    guard matches.count == 1,
      (attribute(matches[0], kAXEnabledAttribute) as? Bool) == true
    else { throw SafariProfileError.ambiguousMenu }

    guard let beforeWindows = try windowSnapshot(ax) else { throw SafariProfileError.windowNotVerified }
    try Task.checkCancellation()
    logger.notice("Pressing Safari profile menu item")
    guard AXUIElementPerformAction(matches[0], kAXPressAction as CFString) == .success else {
      throw SafariProfileError.ambiguousMenu
    }

    let deadline = ContinuousClock.now + .seconds(6)
    while ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(75))
      guard !app.isTerminated else { throw SafariProfileError.windowNotVerified }

      // Safari can be busy building the window. Only repeat the read, never the menu press.
      guard let windows = try windowSnapshot(ax) else { continue }
      let added = windows.subtracting(beforeWindows)
      guard added.count <= 1 else { throw SafariProfileError.windowNotVerified }
      guard let window = added.first,
        hasProfile(profile, in: window),
        let address = addressField(in: window)
      else { continue }

      logger.notice("Delivering URL to verified Safari profile window")
      try Self.deliverAddress(
        url.absoluteString,
        setValue: {
          AXUIElementSetAttributeValue(
            address, kAXValueAttribute as CFString, url.absoluteString as CFString) == .success
        },
        readValue: { self.string(address, kAXValueAttribute) },
        confirm: { AXUIElementPerformAction(address, kAXConfirmAction as CFString) == .success }
      )
      return app.processIdentifier
    }

    throw SafariProfileError.windowNotVerified
  }

  static func deliverAddress(
    _ destination: String,
    setValue: () -> Bool,
    readValue: () -> String?,
    confirm: () -> Bool
  ) throws {
    // Once setValue() runs, Safari may preload or navigate; never silently retry or substitute.
    guard setValue(), readValue() == destination, confirm() else {
      throw SafariProfileError.deliveryUnconfirmed
    }
  }

  private func alreadyRunningSafari(at url: URL) throws -> NSRunningApplication? {
    let canonical = url.standardizedFileURL.resolvingSymlinksInPath().path
    guard ApplicationInfoPlist.bundleIdentifier(at: url) == Self.safariBundleIdentifier else {
      throw SafariProfileError.windowNotVerified
    }
    let running = NSRunningApplication.runningApplications(
      withBundleIdentifier: Self.safariBundleIdentifier
    ).filter {
      !$0.isTerminated
        && $0.bundleURL?.standardizedFileURL.resolvingSymlinksInPath().path == canonical
    }
    if let existing = running.first, running.count == 1 { return existing }
    guard running.isEmpty else { throw SafariProfileError.windowNotVerified }
    return nil
  }

  private func runningSafari(at url: URL) async throws -> NSRunningApplication {
    if let existing = try alreadyRunningSafari(at: url) { return existing }
    let canonical = url.standardizedFileURL.resolvingSymlinksInPath().path

    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    configuration.allowsRunningApplicationSubstitution = false
    let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    guard app.bundleIdentifier == Self.safariBundleIdentifier,
      app.bundleURL?.standardizedFileURL.resolvingSymlinksInPath().path == canonical
    else { throw SafariProfileError.windowNotVerified }
    return app
  }

  static func accessibilityApplication(for app: NSRunningApplication) async throws -> AXUIElement {
    // Launch Services can return a PID before Safari finishes launching. Reserve the
    // menu discovery budget for the period when Safari can answer AX requests.
    let deadline = ContinuousClock.now + .seconds(15)
    while true {
      try Task.checkCancellation()
      guard !app.isTerminated else { throw SafariProfileError.menuUnavailable }
      if app.isFinishedLaunching { break }
      guard ContinuousClock.now < deadline else { throw SafariProfileError.launchTimedOut }
      try await Task.sleep(for: .milliseconds(75))
    }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 2)
    return ax
  }

  private func profileMenu(in app: AXUIElement) async throws -> [AXUIElement] {
    for _ in 0..<40 {
      var value: CFTypeRef?
      let status = AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &value)
      if status == .apiDisabled { throw SafariProfileError.accessibilityRequired }
      if status == .success, let bar = value,
        CFGetTypeID(bar) == AXUIElementGetTypeID()
      {
        let menuBar = unsafeDowncast(bar, to: AXUIElement.self)
        if let fileMenu = descendants(menuBar, depth: 5).first(where: {
          string($0, kAXIdentifierAttribute) == "SafariFileMenu"
        }) {
          let items = descendants(fileMenu, depth: 3).filter {
            SafariProfileMenuItem(identifier: string($0, kAXIdentifierAttribute) ?? "") != nil
          }
          if !items.isEmpty { return items }
        }
      }
      try await Task.sleep(for: .milliseconds(75))
    }
    throw SafariProfileError.menuUnavailable
  }

  private func windowSnapshot(_ app: AXUIElement) throws -> Set<AXUIElement>? {
    var value: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
    if status == .cannotComplete { return nil }
    if status == .apiDisabled { throw SafariProfileError.accessibilityRequired }
    guard status == .success, let windows = value as? [AXUIElement] else {
      throw SafariProfileError.windowNotVerified
    }
    return Set(windows)
  }

  private func hasProfile(_ profile: SafariProfileMenuItem, in window: AXUIElement) -> Bool {
    let buttons = toolbarElements(in: window)
      .compactMap { string($0, kAXIdentifierAttribute) }
      .filter { $0.hasPrefix("TabGroupPickerButton?Profile=") }
    return buttons.count == 1 && profile.matchesWindowProfile(identifier: buttons[0])
  }

  private func addressField(in window: AXUIElement) -> AXUIElement? {
    let fields = toolbarElements(in: window).filter {
      string($0, kAXRoleAttribute) == kAXTextFieldRole
        && string($0, kAXIdentifierAttribute) == "WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD"
    }
    guard fields.count == 1, let field = fields.first,
      let owner = attribute(field, kAXWindowAttribute), CFEqual(owner, window)
    else { return nil }
    var settable = DarwinBoolean(false)
    var actions: CFArray?
    guard AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &settable) == .success,
      settable.boolValue,
      AXUIElementCopyActionNames(field, &actions) == .success,
      (actions as? [String])?.contains(kAXConfirmAction) == true
    else { return nil }
    return field
  }

  private func toolbarElements(in window: AXUIElement) -> [AXUIElement] {
    // Inspect only browser chrome; webpage content must not spoof profile or address controls.
    let toolbars = elements(window, kAXChildrenAttribute).filter {
      string($0, kAXRoleAttribute) == kAXToolbarRole
    }
    guard toolbars.count == 1, let toolbar = toolbars.first else { return [] }
    return descendants(toolbar, depth: 4)
  }

  private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
      return nil
    }
    return value
  }

  private func string(_ element: AXUIElement, _ name: String) -> String? {
    attribute(element, name) as? String
  }

  private func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
    attribute(element, name) as? [AXUIElement] ?? []
  }

  private func descendants(_ element: AXUIElement, depth: Int) -> [AXUIElement] {
    guard depth > 0 else { return [] }
    let children = elements(element, kAXChildrenAttribute)
    return children + children.flatMap { descendants($0, depth: depth - 1) }
  }
}
