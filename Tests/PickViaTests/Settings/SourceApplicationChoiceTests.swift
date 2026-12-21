import Foundation
import PickViaCore
import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI

final class SourceApplicationChoiceTests: XCTestCase {
  func testBundleSelectionReadsNamesAndMergesExactIdentifiers() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let first = try writeApplication("First", id: "dev.fixture.First", in: root)
    let second = try writeApplication("Second", id: "dev.fixture.Second", in: root)
    let selected = try [first, second, first].map(SourceApplicationChoice.init)
    XCTAssertEqual(selected.map(\.name), ["First Receiver", "Second Receiver", "First Receiver"])
    let value = try SourceApplicationChoice.adding(selected, to: " dev.fixture.Kept \n")
    XCTAssertEqual(value, "dev.fixture.Kept\ndev.fixture.First\ndev.fixture.Second")
    XCTAssertEqual(SourceApplicationChoice.condition(in: value),
      .sourceApps(["dev.fixture.Kept", "dev.fixture.First", "dev.fixture.Second"]))
    XCTAssertEqual(SourceApplicationChoice.condition(in: selected[0].identifier), .sourceApp("dev.fixture.First"))
    XCTAssertNil(SourceApplicationChoice.condition(in: "dev.fixture.First\n /wrong id"))

    let invalid = try writeApplication("Broken", id: "dev.fixture.Broken", in: root, includesBinary: false)
    XCTAssertThrowsError(try SourceApplicationChoice(invalid))
    try FileManager.default.createDirectory(at: invalid.appending(path: "Contents/MacOS/Fixture"),
      withIntermediateDirectories: false)
    XCTAssertThrowsError(try SourceApplicationChoice(invalid))
    let fallback = try writeApplication("Fallback", id: "dev.fixture.Fallback", in: root, packageType: nil)
    XCTAssertEqual(try SourceApplicationChoice(fallback).identifier, "dev.fixture.Fallback")
    let wrongType = try writeApplication("Other", id: "dev.fixture.Other", in: root, packageType: "BNDL")
    XCTAssertThrowsError(try SourceApplicationChoice(wrongType))
    XCTAssertThrowsError(try SourceApplicationChoice.adding(selected,
      to: (0..<32).map { "dev.fixture.Existing\($0)" }.joined(separator: "\n")))

    let sameText = "dev.fixture.First\ndev.fixture.Second"
    XCTAssertEqual(try SourceApplicationChoice.adding(selected, to: sameText), sameText)
    XCTAssertEqual(try SourceApplicationChoice.adding([], to: sameText), sameText)
  }

  private func writeApplication(_ name: String, id: String?, in root: URL, includesBinary: Bool = true,
    packageType: String? = "APPL"
  ) throws -> URL {
    let app = root.appending(path: "\(name).app", directoryHint: .isDirectory)
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    let macOS = contents.appending(path: "MacOS", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
    var metadata = ["CFBundleDisplayName": "\(name) Receiver", "CFBundleExecutable": "Fixture"]
    metadata["CFBundleIdentifier"] = id
    metadata["CFBundlePackageType"] = packageType
    let info = try PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0)
    try info.write(to: contents.appending(path: "Info.plist"))
    if includesBinary {
      let binary = macOS.appending(path: "Fixture")
      try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binary)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
    }
    return app
  }
}
