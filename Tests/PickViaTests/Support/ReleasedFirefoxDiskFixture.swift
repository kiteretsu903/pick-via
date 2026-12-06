import Foundation

enum ReleasedFirefoxDiskFixture {
  static func profileChangeDocument(selectedIdentity: String) -> String {
    """
    {
      "schemaVersion": 2,
      "browsers": [
        {
          "id": "org.mozilla.firefox",
          "family": "firefox",
          "displayName": "Firefox",
          "bundleIdentifier": "org.mozilla.firefox",
          "isAvailable": true
        }
      ],
      "targets": [
        {
          "id": "org.mozilla.firefox|\(selectedIdentity)|normal",
          "browserID": "org.mozilla.firefox",
          "label": "Selected Firefox Profile",
          "profileIdentifier": "selected-launch",
          "profileDisplayName": "Selected Display",
          "profileIdentity": "\(selectedIdentity)",
          "mode": "normal",
          "isEnabled": true,
          "sortOrder": 0,
          "origin": "detected",
          "availability": "available",
          "validationError": "Selected runtime-only validation"
        },
        {
          "id": "manual-profile-change",
          "browserID": "org.mozilla.firefox",
          "label": "Manual Firefox",
          "mode": "private",
          "isEnabled": true,
          "sortOrder": 1,
          "origin": "manual",
          "availability": "available"
        },
        {
          "id": "org.mozilla.firefox||private",
          "browserID": "org.mozilla.firefox",
          "label": "Firefox Private Default",
          "mode": "private",
          "isEnabled": true,
          "sortOrder": 2,
          "origin": "detected",
          "availability": "available"
        }
      ]
    }
    """
  }
}
