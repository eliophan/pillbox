// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pillbox",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PillboxEngine", targets: ["PillboxEngine"]),
        .executable(name: "Pillbox", targets: ["PillboxApp"]),
    ],
    targets: [
        // UI-free core: sources, session model, pill state. Never imports AppKit or SwiftUI.
        .target(name: "PillboxEngine"),
        // Menu bar app: NSStatusItem pill and NSPanel list.
        .executableTarget(name: "PillboxApp", dependencies: ["PillboxEngine"]),
        .testTarget(name: "PillboxEngineTests", dependencies: ["PillboxEngine"]),
    ]
)
