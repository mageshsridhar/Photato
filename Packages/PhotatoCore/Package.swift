// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PhotatoCore",
    platforms: [
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "PhotatoCore",
            targets: ["PhotatoCore"]
        )
    ],
    targets: [
        .target(
            name: "PhotatoCore",
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .enableUpcomingFeature("NonisolatedNonsendingByDefault")
            ]
        ),
        .testTarget(
            name: "PhotatoCoreTests",
            dependencies: ["PhotatoCore"]
        )
    ]
)
