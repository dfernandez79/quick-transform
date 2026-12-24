// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "QuickTransform",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "QuickTransformCore", targets: ["QuickTransformCore"]),
        .executable(name: "QuickTransform", targets: ["QuickTransform"]),
    ],
    targets: [
        .target(
            name: "QuickTransformCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "QuickTransform",
            dependencies: ["QuickTransformCore"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("FoundationModels"),
            ]
        ),
        // Phase 1 test harness. Runs inside a test VM only (see scripts/vm-test.sh).
        .executableTarget(
            name: "QTHarness",
            dependencies: ["QuickTransformCore"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedFramework("ApplicationServices"), .linkedFramework("AppKit")]
        ),
        .testTarget(
            name: "QuickTransformCoreTests",
            dependencies: ["QuickTransformCore"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
