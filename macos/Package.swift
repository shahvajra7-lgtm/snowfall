// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SnowfallMac",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "SnowfallCore",
            targets: ["SnowfallCore"]
        ),
        .executable(
            name: "SnowfallApp",
            targets: ["SnowfallApp"]
        )
    ],
    targets: [
        .target(
            name: "SnowfallCore",
            dependencies: []
        ),
        .executableTarget(
            name: "SnowfallApp",
            dependencies: ["SnowfallCore"],
            resources: [
                .copy("Resources/Shaders.metal")
            ]
        ),
        .testTarget(
            name: "SnowfallCoreTests",
            dependencies: ["SnowfallCore"]
        )
    ]
)
