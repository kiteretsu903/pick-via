import Darwin
import Foundation

/// POSIX spelling for paths used across native sender, picker and bridge processes.
public enum PhysicalFilePath {
  public static func existing(at url: URL) -> String? {
    guard url.isFileURL, let resolved = realpath(url.path, nil) else { return nil }
    defer { free(resolved) }
    return String(validatingCString: resolved)
  }

  public static func containingBundle(_ bundle: String?, executable: String?, liveExecutablePath: String?) -> String? {
    guard let bundle, let executable, let liveExecutablePath, executable.utf8.elementsEqual(liveExecutablePath.utf8),
      isInsideContents(executable, bundle: bundle) else { return nil }
    return bundle
  }

  public static func isInsideContents(_ path: String, bundle: String) -> Bool {
    let directory = (bundle + "/Contents/").utf8
    return path.utf8.count > directory.count && path.utf8.starts(with: directory)
  }
}
