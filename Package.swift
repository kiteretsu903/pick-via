// swift-tools-version: 6.0

import PackageDescription

let package = Package(
  name: "PickVia",
  defaultLocalization: "en",
  platforms: [
    .macOS(.v14)
  ],
  products: [
    .library(name: "PickViaCore", targets: ["PickViaCore"]),
    .executable(name: "PickVia", targets: ["PickVia"]),
    .executable(name: "PickViaSettings", targets: ["PickViaSettings"]),
  ],
  targets: [
    .target(name: "PickViaCore", resources: [.process("Resources")]),
    .target(name: "PickViaRuntime", dependencies: ["PickViaCore"]),
    .executableTarget(name: "PickVia", dependencies: ["PickViaRuntime", "PickViaCore"]),
    .target(name: "PickViaSettingsUI", dependencies: ["PickViaRuntime", "PickViaCore"]),
    .executableTarget(name: "PickViaSettings", dependencies: ["PickViaSettingsUI", "PickViaRuntime", "PickViaCore"]),
    .testTarget(name: "PickViaCoreTests", dependencies: ["PickViaCore"]),
    .testTarget(name: "PickViaTests", dependencies: ["PickVia", "PickViaRuntime", "PickViaSettingsUI", "PickViaCore"]),
  ]
)
