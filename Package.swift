// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DraftTailor",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "DraftTailorCore",
            targets: ["DraftTailorCore"]
        ),
        .executable(
            name: "DraftTailor",
            targets: ["DraftTailor"]
        )
    ],
    targets: [
        .target(
            name: "DraftTailorCore",
            path: "Sources/DraftTailorCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "DraftTailor",
            dependencies: ["DraftTailorCore"],
            path: "Sources/DraftTailor",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "DraftTailorTests",
            dependencies: ["DraftTailorCore"],
            path: "Tests/DraftTailorTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
