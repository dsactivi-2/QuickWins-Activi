// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "quickwins-activi",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "QuickWinsCore", targets: ["QuickWinsCore"]),
        .executable(name: "quickwins", targets: ["QuickWinsCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.6.0"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
        // 0.12 ist die letzte Reihe für macOS 14, siehe ADR 0004.
        .package(
            url: "https://github.com/modelcontextprotocol/swift-sdk.git",
            .upToNextMinor(from: "0.12.1")),
    ],
    targets: [
        .target(
            name: "QuickWinsCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: strict
        ),
        .executableTarget(
            name: "QuickWinsCLI",
            dependencies: [
                "QuickWinsCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "MCP", package: "swift-sdk"),
            ],
            swiftSettings: strict
        ),
        .testTarget(
            name: "QuickWinsCoreTests",
            dependencies: ["QuickWinsCore", .product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Fixtures")],
            swiftSettings: strict
        ),
        .testTarget(
            name: "QuickWinsCLITests",
            dependencies: ["QuickWinsCLI", "QuickWinsCore"],
            swiftSettings: strict
        ),
    ]
)

// SwiftUI gibt es nur auf dem Mac. Unter Linux fehlt das Ziel, damit `swift test` dort läuft.
#if os(macOS)
    package.targets += [
        .executableTarget(
            name: "QuickWinsApp",
            dependencies: ["QuickWinsCore"],
            exclude: ["Info.plist"],
            resources: [.copy("Fonts")],
            swiftSettings: strict,
            // Ohne eingebettete Info.plist zeigt macOS die Standardmenüs auf Englisch.
            linkerSettings: [
                .unsafeFlags(
                    ["-sectcreate", "__TEXT", "__info_plist"].flatMap { ["-Xlinker", $0] }
                        + [
                            "-Xlinker",
                            "\(Context.packageDirectory)/Sources/QuickWinsApp/Info.plist",
                        ]
                )
            ]
        ),
        .testTarget(
            name: "QuickWinsAppTests",
            dependencies: ["QuickWinsApp", "QuickWinsCore"],
            swiftSettings: strict
        ),
    ]
#endif
