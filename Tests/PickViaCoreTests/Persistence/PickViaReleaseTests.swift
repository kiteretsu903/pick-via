import Foundation
import Testing

@testable import PickViaCore

struct PickViaReleaseTests {
  @Test func comparesNumericVersionsAndRejectsAmbiguousInput() throws {
    let previous = try #require(PickViaReleaseVersion("1.9.9"))
    let next = try #require(PickViaReleaseVersion("1.10"))
    #expect(next > previous)
    #expect(next == PickViaReleaseVersion("1.10.0"))
    for invalid in ["", "1.2.", "1.2.3.4", "1.02.3", "1.2.-3", "1.2.3-beta", "１.2.3", "1. 2.3", "1000000000.0.0"] {
      #expect(PickViaReleaseVersion(invalid) == nil)
    }
  }

  @Test func acceptsOnlyCanonicalStableTagsAndDerivesItsOwnPage() throws {
    let response = Data(#"{"tag_name":"v1.10.0","draft":false,"prerelease":false,"html_url":"https://untrusted.invalid/","body":"External content"}"#.utf8)
    let release = try PickViaRelease.decode(response)
    #expect(release.version.label == "1.10.0")
    #expect(release.page.absoluteString == "https://github.com/kiteretsu903/pick-via/releases/tag/v1.10.0")
    let historical = try PickViaRelease.decode(Data(#"{"tag_name":"v1.5","draft":false,"prerelease":false}"#.utf8))
    #expect(historical.version == PickViaReleaseVersion("1.5.0"))
    #expect(historical.versionLabel == "1.5")
    #expect(historical.page.absoluteString == "https://github.com/kiteretsu903/pick-via/releases/tag/v1.5")
    for invalid in ["v1", "2.0.0", "v1.2.3?fake=1", "v1.2.3-rc.1", "v1/2/3"] {
      #expect(throws: PickViaRelease.CheckError.unavailable) {
        try PickViaRelease.decode(Data("{\"tag_name\":\"\(invalid)\",\"draft\":false,\"prerelease\":false}".utf8))
      }
    }
    for invalid in [#"{"tag_name":"v1.2.3","draft":true,"prerelease":false}"#,
      #"{"tag_name":"v1.2.3","draft":false,"prerelease":true}"#, #"{"tag_name":"v1.2.3"}"#] {
      #expect(throws: PickViaRelease.CheckError.unavailable) { try PickViaRelease.decode(Data(invalid.utf8)) }
    }
    #expect(throws: PickViaRelease.CheckError.unavailable) {
      try PickViaRelease.decode(Data(repeating: 0x20, count: 262_145))
    }
  }

  @Test func treatsOnlyRateLimitResponsesAsRetryLater() throws {
    try PickViaRelease.validateStatus(200, rateLimitRemaining: "0")
    #expect(throws: PickViaRelease.CheckError.busy) { try PickViaRelease.validateStatus(429, rateLimitRemaining: nil) }
    #expect(throws: PickViaRelease.CheckError.busy) { try PickViaRelease.validateStatus(403, rateLimitRemaining: "0") }
    #expect(throws: PickViaRelease.CheckError.busy) {
      try PickViaRelease.validateStatus(403, rateLimitRemaining: "59", retryAfter: "60")
    }
    #expect(throws: PickViaRelease.CheckError.busy) {
      try PickViaRelease.validateStatus(403, rateLimitRemaining: "59",
        body: Data(#"{"message":"You have exceeded a secondary rate limit."}"#.utf8))
    }
    for status in [301, 401, 403, 404, 500] {
      #expect(throws: PickViaRelease.CheckError.unavailable) {
        try PickViaRelease.validateStatus(status, rateLimitRemaining: nil)
      }
    }
  }
}
