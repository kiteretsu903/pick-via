import PickViaCore
import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI

final class RoutingCaseEditorTests: XCTestCase {
  func testWebPathEditorKeepsEscapedBytesAndInteriorWhitespace() {
    var field = RoutingConditionField(kind: .path)
    field.value = " \n /Research Drafts/%2F/** \n "
    XCTAssertEqual(field.condition, .path("/Research Drafts/%2F/**"))
    XCTAssertEqual(RoutingConditionField(.path("/docs/%2F/*")).condition, .path("/docs/%2F/*"))
  }

  func testDomainAndSourceEditorRoundTripOnlySupportedConditions() {
    let conditions: [RoutingCondition] = [
      .host("example.org", includeSubdomains: true),
      .sourceApp("dev.fixture.First"),
      .sourceApps(["dev.fixture.First", "dev.fixture.Second"]),
      .modifiers([.command, .option]),
    ]
    for condition in conditions { XCTAssertEqual(RoutingConditionField(condition).condition, condition) }
    var source = RoutingConditionField(kind: .sourceApp)
    source.value = "dev.fixture.First\n /wrong id"
    XCTAssertNil(source.condition)
  }
}
