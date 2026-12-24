// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "quickwins-activi",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "QuickWinsCore", targets: ["QuickWinsCore"]),
        .executable(name: "quickwins", targets: ["QuickWinsCLI"]),
    ],
    targets: [
        .target(name: "QuickWinsCore"),
        .executableTarget(name: "QuickWinsCLI", dependencies: ["QuickWinsCore"]),
        .testTarget(name: "QuickWinsCoreTests", dependencies: ["QuickWinsCore"]),
    ]
)
