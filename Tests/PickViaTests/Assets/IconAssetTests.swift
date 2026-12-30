import AppKit
import XCTest

final class IconAssetTests: XCTestCase {
  func testMenuTemplateArtworkIsCenteredWithTransparentOuterEdges() throws {
    let data = try Data(contentsOf: assetURL("PickViaMenuBarTemplate.png"))
    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
    var nonTransparentPixels: [(x: Int, y: Int)] = []

    for y in 0..<bitmap.pixelsHigh {
      for x in 0..<bitmap.pixelsWide {
        if try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent > 0 {
          nonTransparentPixels.append((x, y))
        }
      }
    }

    let minX = try XCTUnwrap(nonTransparentPixels.map(\.x).min())
    let maxX = try XCTUnwrap(nonTransparentPixels.map(\.x).max())
    let minY = try XCTUnwrap(nonTransparentPixels.map(\.y).min())
    let maxY = try XCTUnwrap(nonTransparentPixels.map(\.y).max())

    XCTAssertEqual(minX, bitmap.pixelsWide - 1 - maxX)
    XCTAssertEqual(minY, bitmap.pixelsHigh - 1 - maxY)
    XCTAssertGreaterThan(minX, 0)
    XCTAssertGreaterThan(minY, 0)
  }

  func testGeneratorReproducesBothValidatedAssetsInAlternateOutputDirectory() throws {
    let outputDirectory = FileManager.default.temporaryDirectory
      .appending(path: "pickvia-icon-asset-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: outputDirectory) }

    let generator = Process()
    generator.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    generator.arguments = [
      "swift",
      repositoryRoot.appending(path: "scripts/generate-icons.swift").path,
      "--output-dir",
      outputDirectory.path,
    ]
    try generator.run()
    generator.waitUntilExit()

    XCTAssertEqual(generator.terminationStatus, 0)
    XCTAssertEqual(
      try Data(contentsOf: outputDirectory.appending(path: "PickVia.icns")),
      try Data(contentsOf: assetURL("PickVia.icns"))
    )
    XCTAssertEqual(
      try Data(contentsOf: outputDirectory.appending(path: "PickViaMenuBarTemplate.png")),
      try Data(contentsOf: assetURL("PickViaMenuBarTemplate.png"))
    )
  }

  private func assetURL(_ name: String) -> URL {
    repositoryRoot.appending(path: "Support/Icons/\(name)")
  }

  private var repositoryRoot: URL {
    URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }
}
