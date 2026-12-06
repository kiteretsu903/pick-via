import Foundation

public enum PickerApplicationOrder {
  public enum Direction: Equatable, Sendable {
    case earlier, later
  }

  public static func applying(_ order: [RoutedApplication.ID]?, to applications: [RoutedApplication]) -> [RoutedApplication] {
    guard let order, !order.isEmpty else { return applications }
    var remaining = Dictionary(applications.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let prioritized = order.compactMap { remaining.removeValue(forKey: $0) }
    return prioritized + applications.filter { remaining[$0.id] != nil }
  }

  public static func moving(_ app: RoutedApplication.ID, _ direction: Direction,
    among visible: [RoutedApplication], savedOrder: [RoutedApplication.ID]?) -> [RoutedApplication.ID]? {
    let ordered = applying(savedOrder, to: visible).map(\.id)
    guard let index = ordered.firstIndex(of: app) else { return nil }
    let next = index + (direction == .earlier ? -1 : 1)
    guard ordered.indices.contains(next) else { return nil }
    let saved = savedOrder ?? []
    let known = Set(saved)
    // Keep apps that are temporarily unavailable in their saved positions.
    var merged = saved + ordered.filter { !known.contains($0) }
    guard let from = merged.firstIndex(of: app), let to = merged.firstIndex(of: ordered[next]) else { return nil }
    merged.swapAt(from, to)
    return merged
  }

  static func isValid(_ order: [RoutedApplication.ID]?) -> Bool {
    guard let order else { return true }
    return Set(order).count == order.count && order.allSatisfy { !$0.isEmpty }
  }
}
