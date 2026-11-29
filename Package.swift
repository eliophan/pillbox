// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pillbox",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PillboxEngine", targets: ["PillboxEngine"]),
        .executable(name: "Pillbox", targets: ["PillboxApp"]),
        .executable(name: "pillbox-hook", targets: ["PillboxHook"]),
    ],
    targets: [
        // UI-free core: sources, session model, pill state. Never imports AppKit or SwiftUI.
        .target(name: "PillboxEngine"),
        .executableTarget(name: "PillboxHook", dependencies: ["PillboxEngine"]),
        // Menu bar app: NSStatusItem pill and NSPanel list.
        .executableTarget(name: "PillboxApp", dependencies: ["PillboxEngine"], resources: [.process("Resources")]),
        .testTarget(name: "PillboxEngineTests", dependencies: ["PillboxEngine"]),
    ]
)
