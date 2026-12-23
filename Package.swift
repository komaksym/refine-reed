// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RefineReed",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ReedCore", targets: ["ReedCore"]),
        .library(name: "ReedKit", targets: ["ReedKit"]),
        .executable(name: "RefineReed", targets: ["ReedReed"]),
        .executable(name: "ReedSnapshots", targets: ["ReedSnapshots"]),
        .executable(name: "PolishBenchmark", targets: ["PolishBenchmark"]),
    ],
    targets: [
        .target(
            name: "ReedCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("Security"),
            ]
        ),
        .target(
            name: "ReedKit",
            dependencies: ["ReedCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .executableTarget(
            name: "ReedReed",
            dependencies: ["ReedCore", "ReedKit"]
        ),
        .executableTarget(
            name: "ReedSnapshots",
            dependencies: ["ReedCore", "ReedKit"]
        ),
        .executableTarget(
            name: "PolishBenchmark",
            dependencies: ["ReedCore"],
            path: "Evaluation/PolishBenchmark"
        ),
        .testTarget(
            name: "ReedTests",
            dependencies: ["ReedCore", "ReedKit", "PolishBenchmark"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Network"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
