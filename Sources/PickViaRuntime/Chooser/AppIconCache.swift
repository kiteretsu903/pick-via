import AppKit

/// Caches 2x downsampled target icons so multi-MB app `.icns` bitmaps are released immediately.
@MainActor
package final class AppIconCache {
  package static let shared = AppIconCache(maxEntries: 32)

  private struct Key: Hashable {
    let path: String
    let sizePoints: Int
  }

  private let maxEntries: Int
  private let iconLoader: (String) -> NSImage
  private var entries: [Key: NSImage] = [:]
  private var lruOrder: [Key] = []

  init(
    maxEntries: Int = 32,
    iconLoader: @escaping (String) -> NSImage = { NSWorkspace.shared.icon(forFile: $0) }
  ) {
    self.maxEntries = max(0, maxEntries)
    self.iconLoader = iconLoader
  }

  package func icon(forFile path: String, size: CGFloat) -> NSImage {
    let sizePoints = max(1, Int(ceil(size)))
    let key = Key(path: path, sizePoints: sizePoints)
    if let cached = entries[key] {
      touchLRUKey(key)
      return cached
    }

    let source = iconLoader(path)
    let downsampled = Self.downsample(source, sizePoints: sizePoints)
    if maxEntries > 0 {
      entries[key] = downsampled
      lruOrder.append(key)
      while lruOrder.count > maxEntries {
        let evicted = lruOrder.removeFirst()
        entries.removeValue(forKey: evicted)
      }
    }
    return downsampled
  }

  func clear() {
    entries.removeAll()
    lruOrder.removeAll()
  }

  private func touchLRUKey(_ key: Key) {
    guard let index = lruOrder.firstIndex(of: key), index != lruOrder.count - 1 else { return }
    lruOrder.remove(at: index)
    lruOrder.append(key)
  }

  private static func downsample(_ source: NSImage, sizePoints: Int) -> NSImage {
    let pixelSize = max(1, sizePoints * 2)
    let logicalSize = NSSize(width: sizePoints, height: sizePoints)
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: pixelSize,
      pixelsHigh: pixelSize,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ) else {
      return source
    }
    rep.size = logicalSize

    NSGraphicsContext.saveGraphicsState()
    if let context = NSGraphicsContext(bitmapImageRep: rep) {
      NSGraphicsContext.current = context
      context.imageInterpolation = .high
      let rect = NSRect(origin: .zero, size: logicalSize)
      NSColor.clear.setFill()
      rect.fill(using: .copy)
      source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }
    NSGraphicsContext.restoreGraphicsState()

    let image = NSImage(size: logicalSize)
    image.addRepresentation(rep)
    return image
  }
}
