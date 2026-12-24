import Foundation
import Testing

@testable import PickViaCore

@Suite("Localization runtime")
struct LocalizationTests {
  @Test func registryHasTwelveUniqueAutonymsAndArabicRTL() {
    let expectedCodes: Set<String> = [
      "ar", "de", "en", "es", "fr", "hi", "ja", "ko", "pt-BR", "ru", "zh-Hans", "zh-Hant",
    ]
    #expect(L10n.languages.count == 12)
    #expect(Set(L10n.languages.map(\.code)) == expectedCodes)
    #expect(L10n.languages.allSatisfy { !$0.name.isEmpty })
    #expect(Set(L10n.languages.filter(\.isRightToLeft).map(\.code)) == ["ar"])
    #expect(L10n.isRightToLeft("ar"))
    #expect(!L10n.isRightToLeft("en"))
  }

  @Test func explicitSelectionWinsAndSystemUsesPrimaryOnly() {
    #expect(L10n.resolve(selection: "ja", preferredLanguages: ["de-DE"]) == "ja")
    #expect(L10n.resolve(selection: "system", preferredLanguages: ["de-DE", "fr"]) == "de")
    #expect(L10n.resolve(selection: "system", preferredLanguages: ["xx-ZZ", "ja"]) == "en")
    #expect(L10n.resolve(selection: "system", preferredLanguages: []) == "en")
  }

  @Test(arguments: [
    ("zh-Hant-CN", "zh-Hant"), ("zh-Hans-TW", "zh-Hans"), ("zh-HK", "zh-Hant"),
    ("zh-Latn-TW", "en"), ("zh-TW-u-ca-hans", "zh-Hant"),
    ("pt-BR", "pt-BR"), ("pt", "pt-BR"), ("pt-PT", "pt-BR"),
    ("pt-Latn-BR", "pt-BR"), ("pt-Cyrl-BR", "en"),
    ("ja-Jpan", "ja"), ("ja-Latn", "en"),
    ("ko-Kore", "ko"), ("ko-Latn", "en"),
    ("ru-Cyrl", "ru"), ("ru-Latn", "en"),
    ("ar-Arab", "ar"), ("ar-Latn", "en"),
    ("hi-Deva", "hi"), ("hi-Latn", "en"),
    ("de_DE_u_co_phonebk", "de"), ("fr-Arab", "en"),
    ("it-IT", "en"), ("he-IL", "en"),
  ])
  func scriptsRegionsAndExtensions(pair: (String, String)) {
    #expect(L10n.match(pair.0) == pair.1)
  }

  @Test func interpolationDoesNotRecursivelyInterpretUserNames() {
    #expect(
      L10n.interpolate("{1} / {0}", arguments: ["name {1}", "second"]) == "second / name {1}")
    #expect(L10n.interpolate("{0} {4}", arguments: ["📚"]) == "📚 {4}")
  }

  @Test func nativeResourceTablesLoadTranslatedValues() {
    #expect(L10n.translate("Language", locale: "de") == "Sprache")
    #expect(L10n.translate("Language", locale: "zh-Hans") == "语言")
    #expect(L10n.translate("Language", locale: "ar") == "اللغة")
  }

  @Test func browserWindowMessagesUseTheSelectedLocaleAndPreserveProfileNames() {
    let profile = "仕事 {1} · Work"
    let titlesAndHelp = [
      "Open links in a new window",
      "Could not save the browser target setting.",
    ]
    let accessibilityLabels = [
      "Open links in a new window for {0}",
    ]
    for language in L10n.languages where language.code != "en" {
      for key in titlesAndHelp {
        #expect(L10n.translate(key, locale: language.code) != key, "\(language.code): \(key)")
      }
      for key in accessibilityLabels {
        let label = L10n.translate(key, arguments: [profile], locale: language.code)
        #expect(label != L10n.interpolate(key, arguments: [profile]), "\(language.code): \(key)")
        #expect(label.components(separatedBy: profile).count == 2, "\(language.code): \(key)")
        #expect(!label.contains("{0}"), "\(language.code): \(key)")
      }
    }
  }

  // Exercises Foundation's native .strings loading for every locale, including
  // script/region resource names that SwiftPM lowercases during packaging.
  @Test func allNativeTablesMatchReviewedCatalogs() throws {
    let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    for language in L10n.languages {
      let url = root.appendingPathComponent("Localization/app/\(language.code).json")
      let expected = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
      for (key, value) in expected {
        #expect(L10n.translate(key, locale: language.code) == value)
      }
    }
  }

  @Test func fallback() {
    #expect(L10n.translate("Missing", locale: "unsupported") == "Missing")
    #expect(
      L10n.translate("Version {0} ({1})", arguments: ["1.4", "5"], locale: "en")
        == "Version 1.4 (5)")
    #expect(
      L10n.translate("Unknown external detail", locale: "unsupported") == "Unknown external detail")
  }
}
