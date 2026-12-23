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

  @Test func derivesReleaseNotesURLOnlyForCanonicalVersions() {
    #expect(
      PickViaRelease.notes(forInstalledVersion: "1.10.0")?.absoluteString
        == "https://github.com/kiteretsu903/pick-via/releases/tag/v1.10.0"
    )
    #expect(
      PickViaRelease.notes(forInstalledVersion: "1.5")?.absoluteString
        == "https://github.com/kiteretsu903/pick-via/releases/tag/v1.5"
    )
    for invalid in ["", "1", "1.2.3-beta", "1.2.3?fake=1", "1/2/3"] {
      #expect(PickViaRelease.notes(forInstalledVersion: invalid) == nil)
    }
  }
}
