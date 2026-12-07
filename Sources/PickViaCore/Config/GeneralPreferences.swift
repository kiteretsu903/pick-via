import Foundation

/// General settings held by the app and persisted through UserDefaults.
public struct GeneralPreferences: Equatable, Sendable {
  public enum Density: Int, CaseIterable, Codable, Identifiable, Sendable {
    case compact = 0, balanced = 1, spacious = 2
    public var id: Int { rawValue }
  }

  public enum IconSize: Int, CaseIterable, Codable, Identifiable, Sendable {
    case small = 22, medium = 26, large = 32, extraLarge = 40, largest = 48
    public var id: Int { rawValue }
  }

  public var showsURLInChooser: Bool
  public var chooserDensity: Density
  public var reducesPickerMotion: Bool
  public var usesLiquidGlass: Bool
  public var language: String
  public var autoRescanAndClean: Bool

  public init(showsURLInChooser: Bool = true, chooserDensity: Density = .compact,
    reducesPickerMotion: Bool = false, usesLiquidGlass: Bool = true, language: String = L10n.system,
    autoRescanAndClean: Bool = true
  ) {
    self.showsURLInChooser = showsURLInChooser
    self.chooserDensity = chooserDensity
    self.reducesPickerMotion = reducesPickerMotion
    self.usesLiquidGlass = usesLiquidGlass
    self.language = language
    self.autoRescanAndClean = autoRescanAndClean
  }

  public static func isLanguageIdentifier(_ value: String) -> Bool {
    let bytes = value.utf8.prefix(36)
    func letter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) }
    guard bytes.count <= 35 else { return false }
    let parts = value.split(separator: "-", omittingEmptySubsequences: false)
    guard let first = parts.first, (2...8).contains(first.utf8.count), first.utf8.allSatisfy(letter) else { return false }
    return parts.dropFirst().allSatisfy { part in
      (2...8).contains(part.utf8.count) && part.utf8.allSatisfy { letter($0) || (48...57).contains($0) }
    }
  }

}
