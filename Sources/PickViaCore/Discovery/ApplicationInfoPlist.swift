import Foundation

/// Reads app bundle metadata directly from `Contents/Info.plist` without
/// populating Foundation's process-global `CFBundle` cache for external apps.
package enum ApplicationInfoPlist {
  package static func read(at application: URL) -> [String: Any]? {
    let infoURL = application.appending(path: "Contents/Info.plist")
    guard let data = try? Data(contentsOf: infoURL),
      let info = try? PropertyListSerialization.propertyList(
        from: data, options: [], format: nil) as? [String: Any]
    else { return nil }
    return info
  }

  package static func bundleIdentifier(at application: URL) -> String? {
    read(at: application)?["CFBundleIdentifier"] as? String
  }
}
