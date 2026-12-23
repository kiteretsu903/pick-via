import Foundation

public struct PickViaReleaseVersion: Comparable, Sendable {
  private let components: [Int]

  public init?(_ value: String) {
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    guard (1...3).contains(parts.count) else { return nil }
    var components: [Int] = []
    for part in parts {
      guard (1...9).contains(part.utf8.count), part.utf8.allSatisfy({ (48...57).contains($0) }),
        part == "0" || part.first != "0", let number = Int(part) else { return nil }
      components.append(number)
    }
    self.components = components + Array(repeating: 0, count: 3 - components.count)
  }

  public var label: String { components.map(String.init).joined(separator: ".") }

  public static func < (lhs: Self, rhs: Self) -> Bool {
    lhs.components.lexicographicallyPrecedes(rhs.components)
  }
}

public enum PickViaRelease {
  public static let releasesPage = URL(string: "https://github.com/kiteretsu903/pick-via/releases")!

  public static func notes(forInstalledVersion value: String) -> URL? {
    guard PickViaReleaseVersion(value) != nil, value.contains(".") else { return nil }
    return releasesPage.appending(path: "tag/v\(value)")
  }
}
