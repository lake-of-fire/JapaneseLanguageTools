// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "JapaneseLanguageTools",
    platforms: [.macOS("15.0"), .iOS(.v15), .watchOS(.v4)],
    products: [
        .library(name: "JapaneseText", targets: ["JapaneseText"]),
        .library(
            name: "JapaneseLanguageTools",
            targets: ["JapaneseLanguageTools"]),
    ],
    dependencies: [
        .package(url: "https://github.com/lake-of-fire/Mute.git", branch: "master"),
    ],
    targets: [
        .target(name: "JapaneseText"),
        .testTarget(name: "JapaneseTextTests", dependencies: ["JapaneseText"]),
        .target(
            name: "JapaneseLanguageTools",
            dependencies: [
                "JapaneseText",
                .product(name: "Mute", package: "Mute"),
            ],
            resources: [
                .copy("Resources/tofugu-audio-index.tsv"),
            ]
        ),
        .testTarget(
            name: "JapaneseLanguageToolsTests",
            dependencies: ["JapaneseLanguageTools"]
        ),
        .executableTarget(
            name: "TofuguAudioIndexSQLiteBuilder",
            dependencies: [],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        )
    ]
)
