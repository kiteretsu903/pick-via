import AppKit
import XCTest

@testable import PickViaRuntime

@MainActor
final class AppIconCacheTests: XCTestCase {
  func testDownsamplesLargeIconToTwoXBitmapRepresentationAndReusesCacheEntry() throws {
    var loadCount = 0
    let cache = AppIconCache(maxEntries: 8) { _ in
      loadCount += 1
      return Self.makeSolidImage(pixelSize: 512)
    }

    let first = cache.icon(forFile: "/Applications/Example.app", size: 22)
    let second = cache.icon(forFile: "/Applications/Example.app", size: 22)

    XCTAssertEqual(loadCount, 1)
    XCTAssertTrue(first === second)
    XCTAssertEqual(first.size, NSSize(width: 22, height: 22))
    let rep = try XCTUnwrap(first.representations.only as? NSBitmapImageRep)
    XCTAssertEqual(rep.pixelsWide, 44)
    XCTAssertEqual(rep.pixelsHigh, 44)
  }

  func testEvictsLeastRecentlyUsedEntryWhenCapacityIsExceeded() {
    var loadedPaths: [String] = []
    let cache = AppIconCache(maxEntries: 2) { path in
      loadedPaths.append(path)
      return Self.makeSolidImage(pixelSize: 64)
    }

    _ = cache.icon(forFile: "/Applications/A.app", size: 22)
    _ = cache.icon(forFile: "/Applications/B.app", size: 22)
    // Touch A so B becomes the least recently used item.
    _ = cache.icon(forFile: "/Applications/A.app", size: 22)
    _ = cache.icon(forFile: "/Applications/C.app", size: 22)

    XCTAssertEqual(loadedPaths, ["/Applications/A.app", "/Applications/B.app", "/Applications/C.app"])

    // A remains cached; B was evicted and reloads.
    _ = cache.icon(forFile: "/Applications/A.app", size: 22)
    _ = cache.icon(forFile: "/Applications/B.app", size: 22)
    XCTAssertEqual(loadedPaths, [
      "/Applications/A.app",
      "/Applications/B.app",
      "/Applications/C.app",
      "/Applications/B.app",
    ])
  }

  private static func makeSolidImage(pixelSize: Int) -> NSImage {
    let image = NSImage(size: NSSize(width: pixelSize, height: pixelSize))
    image.lockFocus()
    NSColor.systemBlue.setFill()
    NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize).fill()
    image.unlockFocus()
    return image
  }
}

private extension Array {
  var only: Element? { count == 1 ? first : nil }
}
