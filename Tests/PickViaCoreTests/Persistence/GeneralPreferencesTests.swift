import Testing
@testable import PickViaCore

struct GeneralPreferencesTests {
  @Test func languageSyntaxCoversCurrentChoicesAndRejectsMalformedCodes() {
    #expect(L10n.languages.allSatisfy { GeneralPreferences.isLanguageIdentifier($0.code) })
    #expect(GeneralPreferences.isLanguageIdentifier(L10n.system))
    for malformed in ["e9", "en-0123456789", "en--US", "https:foo", "en_XX", "", "en-x-private"] {
      #expect(!GeneralPreferences.isLanguageIdentifier(malformed))
    }
  }
}
