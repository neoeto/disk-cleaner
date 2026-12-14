// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DiskLens",
    platforms: [
        .macOS(.v11)
    ],
    products: [
        .executable(name: "DiskLens", targets: ["DiskLensApp"]),
        .library(name: "DiskCore", targets: ["DiskCore"]),
        .library(name: "CleanerKit", targets: ["CleanerKit"])
    ],
    targets: [
        .target(
            name: "DiskCore",
            path: "Sources/DiskCore"
        ),
        .target(
            name: "CleanerKit",
            dependencies: ["DiskCore"],
            path: "Sources/CleanerKit"
        ),
        .executableTarget(
            name: "DiskLensApp",
            dependencies: ["DiskCore", "CleanerKit"],
            path: "Sources/DiskLensApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Quartz")
            ]
        ),
        .testTarget(
            name: "DiskCoreTests",
            dependencies: ["DiskCore"],
            path: "Tests/DiskCoreTests"
        ),
        .testTarget(
            name: "CleanerKitTests",
            dependencies: ["CleanerKit", "DiskCore"],
            path: "Tests/CleanerKitTests"
        )
    ]
)
