// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReadLocalCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ReadLocalCore",
            targets: ["ReadLocalCore"]
        )
    ],
    targets: [
        .target(
            name: "ReadLocalCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "ReadLocalCoreTests",
            dependencies: ["ReadLocalCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
