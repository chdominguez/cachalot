// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Cachalot",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Cachalot", targets: ["Cachalot"]),
    ],
    targets: [
        // Pure, platform-light logic. Everything here is unit tested.
        .target(name: "CachalotCore"),
        // The menu bar app: audio, speech, hotkey, Orca integration, UI.
        .executableTarget(
            name: "Cachalot",
            dependencies: ["CachalotCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .testTarget(name: "CachalotCoreTests", dependencies: ["CachalotCore"]),
    ]
)
