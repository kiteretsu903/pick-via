#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

struct GlowLobe {
  let center: CGPoint
  let radius: CGFloat
  let red: CGFloat
  let green: CGFloat
  let blue: CGFloat
  let peakAlpha: CGFloat
}

let canvasSize = CGSize(width: 640, height: 373)
let outputPath =
  CommandLine.arguments.dropFirst().first
  ?? "Support/DMG/dmg-background.tiff"
let outputURL = URL(fileURLWithPath: outputPath)

func renderPNG(scale: Int, to destination: URL) throws {
  let pixelWidth = Int(canvasSize.width) * scale
  let pixelHeight = Int(canvasSize.height) * scale

  guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
    let context = CGContext(
      data: nil,
      width: pixelWidth,
      height: pixelHeight,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: sRGB,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
  else {
    fatalError("Could not create sRGB CGContext")
  }

  context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
  context.interpolationQuality = .high
  context.setAllowsAntialiasing(true)
  context.setShouldAntialias(true)

  // Pure white background
  context.setFillColor(CGColor(colorSpace: sRGB, components: [1, 1, 1, 1])!)
  context.fill(CGRect(origin: .zero, size: canvasSize))

  // Soft subtle PickVia brand-colored aura centered behind PickVia.app (Finder y=150 -> AppKit y=223)
  let lobes: [GlowLobe] = [
    // Broad soft royal-periwinkle base halo
    GlowLobe(center: CGPoint(x: 320, y: 223), radius: 138, red: 0.30, green: 0.45, blue: 1.00, peakAlpha: 0.16),
    // Electric cobalt left-center glow (matching the icon's primary routing paths)
    GlowLobe(center: CGPoint(x: 282, y: 220), radius: 108, red: 0.22, green: 0.42, blue: 1.00, peakAlpha: 0.20),
    // Soft violet-iris upper-right glow (echoing the upper-right violet accent dot)
    GlowLobe(center: CGPoint(x: 356, y: 250), radius: 102, red: 0.56, green: 0.36, blue: 1.00, peakAlpha: 0.22),
    // Soft coral-rose lower-right accent (echoing the lower-right coral dot)
    GlowLobe(center: CGPoint(x: 354, y: 188), radius: 92, red: 1.00, green: 0.44, blue: 0.54, peakAlpha: 0.17),
    // Airy sky-blue lower-left lift
    GlowLobe(center: CGPoint(x: 294, y: 186), radius: 96, red: 0.28, green: 0.68, blue: 1.00, peakAlpha: 0.14),
  ]

  let stops: [(CGFloat, CGFloat)] = [
    (0.00, 1.00),
    (0.28, 0.72),
    (0.56, 0.32),
    (0.80, 0.08),
    (1.00, 0.00),
  ]

  for lobe in lobes {
    let colors = stops.map { _, factor in
      CGColor(
        colorSpace: sRGB,
        components: [lobe.red, lobe.green, lobe.blue, lobe.peakAlpha * factor]
      )!
    } as CFArray
    let locations = stops.map { $0.0 }
    guard let gradient = CGGradient(colorsSpace: sRGB, colors: colors, locations: locations) else {
      continue
    }
    context.drawRadialGradient(
      gradient,
      startCenter: lobe.center,
      startRadius: 0,
      endCenter: lobe.center,
      endRadius: lobe.radius,
      options: []
    )
  }

  // Two clean minimal instruction lines below the icon and Finder label
  let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = graphicsContext

  let paragraphStyle = NSMutableParagraphStyle()
  paragraphStyle.alignment = .center

  let primaryAttributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 17, weight: .semibold),
    .foregroundColor: NSColor(srgbRed: 0.114, green: 0.114, blue: 0.122, alpha: 1.0),
    .paragraphStyle: paragraphStyle,
    .kern: -0.2,
  ]
  "Double-click PickVia to open".draw(
    in: NSRect(x: 0, y: 80, width: canvasSize.width, height: 24),
    withAttributes: primaryAttributes
  )

  let secondaryAttributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 13, weight: .regular),
    .foregroundColor: NSColor(srgbRed: 0.431, green: 0.431, blue: 0.451, alpha: 1.0),
    .paragraphStyle: paragraphStyle,
  ]
  "Installs automatically to Applications".draw(
    in: NSRect(x: 0, y: 56, width: canvasSize.width, height: 19),
    withAttributes: secondaryAttributes
  )

  NSGraphicsContext.restoreGraphicsState()

  guard let cgImage = context.makeImage() else {
    fatalError("Could not snapshot CGImage")
  }
  let bitmap = NSBitmapImageRep(cgImage: cgImage)
  bitmap.size = canvasSize
  guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Could not encode PNG representation")
  }
  try pngData.write(to: destination)
}

try FileManager.default.createDirectory(
  at: outputURL.deletingLastPathComponent(),
  withIntermediateDirectories: true
)

let ext = outputURL.pathExtension.lowercased()
if ext == "png" {
  try renderPNG(scale: 2, to: outputURL)
} else {
  let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("pickvia-dmg-bg-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: tempDir) }

  let png1x = tempDir.appendingPathComponent("dmg-background.png")
  let png2x = tempDir.appendingPathComponent("dmg-background@2x.png")
  try renderPNG(scale: 1, to: png1x)
  try renderPNG(scale: 2, to: png2x)

  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
  process.arguments = ["-cathidpicheck", png1x.path, png2x.path, "-out", outputURL.path]
  let errPipe = Pipe()
  process.standardError = errPipe
  try process.run()
  process.waitUntilExit()
  if process.terminationStatus != 0 {
    let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    fputs("tiffutil failed (\(process.terminationStatus)): \(errText)\n", stderr)
    exit(1)
  }
}
