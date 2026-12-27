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
        // QuickJS-ng, vendored. See its README to update it.
        .target(
            name: "CQuickJS",
            exclude: ["LICENSE", "README.md"],
            cSettings: [
                .unsafeFlags(["-Os", "-w"]), // unoptimized it is slow and needs more stack
                .define("NDEBUG", .when(configuration: .release)),
            ]
        ),
        .target(
            name: "QuickTransformCore",
            dependencies: ["CQuickJS"],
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
            dependencies: ["QuickTransformCore", "FakeServer"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedFramework("ApplicationServices"), .linkedFramework("AppKit")]
        ),
        // Stands in for a model's server in the unit tests and the harness.
        .target(name: "FakeServer", swiftSettings: [.swiftLanguageMode(.v6)]),
        .testTarget(
            name: "QuickTransformCoreTests",
            dependencies: ["QuickTransformCore", "FakeServer"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
