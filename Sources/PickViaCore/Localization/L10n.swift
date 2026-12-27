import Foundation

public struct AppLanguage: Codable, Identifiable, Sendable, Equatable {
  public let code: String
  public let name: String
  public let dir: String
  public var id: String { code }
  public var isRightToLeft: Bool { dir == "rtl" }
}

/// App language is independent of macOS's language. System mode follows only the
/// primary preference: an unsupported primary must not select a secondary language.
public enum L10n {
  public static let preferenceKey = "appLanguage"
  public static let system = "system"

  private static let resourceRootURL: URL? = {
    let fm = FileManager.default
    if let mainResources = Bundle.main.resourceURL {
      if fm.fileExists(atPath: mainResources.appendingPathComponent("locales.json").path) {
        return mainResources
      }
      let embedded = mainResources.appendingPathComponent("PickVia_PickViaCore.bundle")
      let embeddedContents = embedded.appendingPathComponent("Contents/Resources")
      if fm.fileExists(atPath: embeddedContents.appendingPathComponent("locales.json").path) {
        return embeddedContents
      }
      if fm.fileExists(atPath: embedded.appendingPathComponent("locales.json").path) {
        return embedded
      }
    }
    #if PICKVIA_E2E_AUTOMATION
      return Bundle.main.resourceURL
    #else
      return Bundle.module.resourceURL
    #endif
  }()

  public static let languages: [AppLanguage] = {
    guard let url = resourceRootURL?.appendingPathComponent("locales.json"),
      let data = try? Data(contentsOf: url),
      let result = try? JSONDecoder().decode([AppLanguage].self, from: data)
    else { return [AppLanguage(code: "en", name: "English", dir: "ltr")] }
    return result
  }()

  private static let supportedCodes = Set(languages.map(\.code))
  private static let rtlCodes = Set(languages.lazy.filter(\.isRightToLeft).map(\.code))
  private static let nonLatinScripts = [
    "ja": "jpan", "ko": "kore", "ru": "cyrl", "ar": "arab", "hi": "deva",
  ]
  private static let cache = L10nCache(resourceRootURL: resourceRootURL, supportedCodes: supportedCodes)

  public static var currentCode: String {
    cache.currentCode {
      resolve(
        selection: UserDefaults.standard.string(forKey: preferenceKey) ?? system,
        preferredLanguages: Locale.preferredLanguages)
    }
  }

  // These resource keys were checked on 27.3. They are not a stable interface.
  // Only quote a label if the installed pane still assigns the same meaning to its key.
  private static let privacyPane = Bundle(url: URL(
    filePath: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex", directoryHint: .isDirectory))
  private static let privacyKeys = [
    "System & App Protection Override": "ACCESSIBILITY",
    "Choose Apps": "ACCESSIBILITY_ADD_CHOOSE_APPS",
    "Always": "ACCESSIBILITY_DESTINATION_ALLOWED",
    "Ask First": "ACCESSIBILITY_DESTINATION_ASK",
    "Override System Protections": "ACCESSIBILITY_ADD_BYPASS",
    "Access to Protected Folders": "FILES_ADDITIONAL_ACCESS",
    "Live Activity": "ACCESSIBILITY_LIVE_ACTIVITY_TITLE",
    "No Items": "No Items",
    "Cancel": "CANCEL",
    "Choose Apps for “%@” to Control": "ACCESSIBILITY_ADD_TITLE %@",
    "Add": "APP_PICKER_ADD",
    "Done": "DONE",
    "Files & Folders": "FILE_ACCESS_COMBINED",
  ]

  package static func systemLabel(_ key: String) -> String {
    let languages = CFPreferencesCopyValue(
      "AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
    ) as? [String] ?? Locale.preferredLanguages
    if #available(macOS 27.3, *), let resource = privacyKeys[key], let privacyPane,
      privacyPane.localizedString(forKey: resource, value: nil, table: nil, localizations: [.init(identifier: "en")]) == key
    {
      return privacyPane.localizedString(
        forKey: resource, value: key, table: nil, localizations: languages.map { .init(identifier: $0) })
    }
    return translate(key, locale: resolve(selection: system, preferredLanguages: languages))
  }

  public static func invalidateCache() {
    cache.invalidateCurrentCode()
  }

  public static func resolve(selection: String, preferredLanguages: [String]) -> String {
    let requested = selection == system ? (preferredLanguages.first ?? "en") : selection
    return match(requested)
  }

  public static func match(_ identifier: String) -> String {
    // Stop at BCP 47 extension singletons so extension values are never scripts.
    let raw = identifier.replacingOccurrences(of: "_", with: "-").split(separator: "-")
    var parts: [Substring] = []
    parts.reserveCapacity(raw.count)
    for part in raw {
      if part.count == 1 { break }
      parts.append(part)
    }
    guard let first = parts.first else { return "en" }
    let language = first.lowercased()
    let script = parts.dropFirst().first { $0.count == 4 }?.lowercased()
    let region = parts.dropFirst().first { $0.count == 2 || $0.count == 3 }?.uppercased()
    if language == "zh" {
      if let script, !["hans", "hant"].contains(script) { return "en" }
      if script == "hant" { return "zh-Hant" }
      if script == "hans" { return "zh-Hans" }
      return ["TW", "HK", "MO"].contains(region ?? "") ? "zh-Hant" : "zh-Hans"
    }
    if language == "pt" {
      guard script == nil || script == "latn" else { return "en" }
      return "pt-BR"
    }
    if let script {
      let candidate = language + "-" + script.prefix(1).uppercased() + script.dropFirst()
      if supportedCodes.contains(candidate) { return candidate }
      // Do not silently override an explicitly unsupported script.
      if script != (nonLatinScripts[language] ?? "latn") { return "en" }
    }
    if supportedCodes.contains(language) { return language }
    let normalized = parts.joined(separator: "-")
    return supportedCodes.first { $0.caseInsensitiveCompare(normalized) == .orderedSame } ?? "en"
  }

  public static func isRightToLeft(_ code: String) -> Bool {
    rtlCodes.contains(code)
  }

  public static func tr(_ key: String, _ arguments: String...) -> String {
    translate(key, arguments: arguments, locale: currentCode)
  }

  public static func translate(_ key: String, arguments: [String] = [], locale: String) -> String {
    let template = cache.template(forKey: key, locale: locale)
    if arguments.isEmpty { return template }
    return interpolate(template, arguments: arguments)
  }

  /// One-pass interpolation: braces inside user-controlled names are literal.
  public static func interpolate(_ template: String, arguments: [String]) -> String {
    guard !arguments.isEmpty else { return template }
    let bytes = Array(template.utf8)
    let count = bytes.count
    var output: [UInt8]?
    var lastFlush = 0
    var index = 0
    while index < count {
      if bytes[index] == 0x7B {  // '{'
        var cursor = index + 1
        var parsedIndex = 0
        var hasDigits = false
        var overflow = false
        while cursor < count {
          let byte = bytes[cursor]
          if byte >= 0x30 && byte <= 0x39 {
            hasDigits = true
            let digit = Int(byte - 0x30)
            if parsedIndex <= (Int.max - digit) / 10 {
              parsedIndex = parsedIndex * 10 + digit
            } else {
              overflow = true
            }
            cursor += 1
          } else {
            break
          }
        }
        if hasDigits && !overflow && cursor < count && bytes[cursor] == 0x7D
          && arguments.indices.contains(parsedIndex)
        {
          if output == nil {
            output = []
            output!.reserveCapacity(count + arguments[parsedIndex].utf8.count)
          }
          if index > lastFlush {
            output!.append(contentsOf: bytes[lastFlush..<index])
          }
          output!.append(contentsOf: arguments[parsedIndex].utf8)
          index = cursor + 1
          lastFlush = index
          continue
        }
      }
      index += 1
    }
    guard var result = output else { return template }
    if lastFlush < count {
      result.append(contentsOf: bytes[lastFlush..<count])
    }
    return String(decoding: result, as: UTF8.self)
  }
}

private final class L10nCache: @unchecked Sendable {
  private let lock = NSLock()
  private let resourceRootURL: URL?
  private let supportedCodes: Set<String>
  private var cachedCurrentCode: String?
  private var cacheGeneration: UInt64 = 0
  private var englishTable: [String: String]?
  private var activeLocale: (code: String, table: [String: String])?
  private var observers: [any NSObjectProtocol] = []

  init(resourceRootURL: URL?, supportedCodes: Set<String>) {
    self.resourceRootURL = resourceRootURL
    self.supportedCodes = supportedCodes
    let defaultsObserver = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification,
      object: UserDefaults.standard,
      queue: nil
    ) { [weak self] _ in
      self?.invalidateCurrentCode()
    }
    let localeObserver = NotificationCenter.default.addObserver(
      forName: NSLocale.currentLocaleDidChangeNotification,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      self?.invalidateCurrentCode()
    }
    observers = [defaultsObserver, localeObserver]
  }

  deinit {
    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  func currentCode(compute: () -> String) -> String {
    lock.lock()
    if let cached = cachedCurrentCode {
      lock.unlock()
      return cached
    }
    let generation = cacheGeneration
    lock.unlock()
    let computed = compute()
    lock.lock()
    if cacheGeneration == generation {
      cachedCurrentCode = computed
    }
    lock.unlock()
    return computed
  }

  func invalidateCurrentCode() {
    lock.lock()
    cacheGeneration &+= 1
    cachedCurrentCode = nil
    lock.unlock()
  }

  func template(forKey key: String, locale: String) -> String {
    lock.lock()
    defer { lock.unlock() }

    if locale != "en" && supportedCodes.contains(locale) {
      let table: [String: String]
      if let activeLocale, activeLocale.code == locale {
        table = activeLocale.table
      } else {
        table = loadStringsTable(for: locale)
        activeLocale = (locale, table)
      }
      if let localized = table[key] {
        return localized
      }
    }

    if let englishTable {
      return englishTable[key] ?? key
    }
    let english = loadStringsTable(for: "en")
    englishTable = english
    return english[key] ?? key
  }

  private func loadStringsTable(for code: String) -> [String: String] {
    guard let root = resourceRootURL else { return [:] }
    let fm = FileManager.default
    let candidates = [
      root.appendingPathComponent("\(code).lproj/Localizable.strings"),
      root.appendingPathComponent("\(code.lowercased()).lproj/Localizable.strings"),
    ]
    for url in candidates where fm.fileExists(atPath: url.path) {
      guard let data = try? Data(contentsOf: url),
        let plist = try? PropertyListSerialization.propertyList(
          from: data, options: [], format: nil) as? [String: String]
      else { continue }
      return plist
    }
    return [:]
  }
}
