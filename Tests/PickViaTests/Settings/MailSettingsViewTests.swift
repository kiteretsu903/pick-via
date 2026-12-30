import Foundation
import PickViaCore
import XCTest

@testable import PickViaSettingsUI

final class MailSettingsViewTests: XCTestCase {
  func testMailRowsPreserveConfiguredOrderAndAvailability() {
    let missing = RoutedApplication(
      id: AppModelTestFixtures.outlook.id,
      displayName: "Microsoft Outlook",
      bundleIdentifier: "com.microsoft.Outlook",
      capabilities: [.mail(isAvailable: false)],
      applicationURL: URL(fileURLWithPath: "/Applications/Microsoft Outlook.app")
    )
    let rows = makeMailSettingsRows(
      applications: [missing, AppModelTestFixtures.appleMail],
      targets: [AppModelTestFixtures.outlookTarget, AppModelTestFixtures.appleMailTarget]
    )

    XCTAssertEqual(rows.map(\.targetID), [AppModelTestFixtures.appleMailTarget.id, AppModelTestFixtures.outlookTarget.id])
    XCTAssertEqual(rows.map(\.isAvailable), [true, false])
  }
}
