// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Cachalot",
    platforms: [.macOS(.v26), .iOS(.v18)],
    products: [
        .executable(name: "Cachalot", targets: ["Cachalot"]),
        .library(name: "CachalotCore", targets: ["CachalotCore"]),
        .library(name: "CachalotKit", targets: ["CachalotKit"]),
    ],
    targets: [
        // Pure logic: parsing, turn-taking, text cleanup. Everything here is unit tested.
        .target(name: "CachalotCore"),
        // Shared by the Mac and iPhone apps: audio engine, speech recognition, voices.
        .target(
            name: "CachalotKit",
            dependencies: ["CachalotCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The macOS menu bar app: hotkey, Accessibility, Orca CLI, UI.
        .executableTarget(
            name: "Cachalot",
            dependencies: ["CachalotCore", "CachalotKit"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        // Development: exercises the direct Orca connection from the terminal.
        .executableTarget(
            name: "cachalot-probe",
            dependencies: ["CachalotCore", "CachalotKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "CachalotCoreTests", dependencies: ["CachalotCore"], resources: [.copy("Fixtures")]),
    ]
)
