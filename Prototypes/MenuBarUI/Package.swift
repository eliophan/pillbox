// swift-tools-version: 6.0
// PROTOTYPE — throwaway. Answers: "What should the Pillbox pill and panel look like?"
import PackageDescription

let package = Package(
    name: "PillboxPrototype",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "PillboxPrototype",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
