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
            ],
            swiftSettings: strict
        ),
        .testTarget(
            name: "QuickWinsCoreTests",
            dependencies: ["QuickWinsCore", .product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Fixtures")],
            swiftSettings: strict
        ),
    ]
)
