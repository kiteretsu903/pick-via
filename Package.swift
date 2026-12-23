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
  dependencies: [
    .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
  ],
  targets: [
    .target(name: "PickViaCore", resources: [.process("Resources")]),
    .target(
      name: "PickViaRuntime",
      dependencies: [
        "PickViaCore",
        .product(name: "Sparkle", package: "Sparkle"),
      ]
    ),
    .executableTarget(name: "PickVia", dependencies: ["PickViaRuntime", "PickViaCore"]),
    .target(name: "PickViaSettingsUI", dependencies: ["PickViaRuntime", "PickViaCore"]),
    .executableTarget(name: "PickViaSettings", dependencies: ["PickViaSettingsUI", "PickViaRuntime", "PickViaCore"]),
    .testTarget(name: "PickViaCoreTests", dependencies: ["PickViaCore"]),
    .testTarget(name: "PickViaTests", dependencies: ["PickVia", "PickViaRuntime", "PickViaSettingsUI", "PickViaCore"]),
  ]
)
