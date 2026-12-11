// swift-tools-version:5.9
import PackageDescription

// DadBodCore holds everything that isn't UI: the server's data types, the server client,
// strength math (estimated 1-rep max, quick weight picks) and a demo backend for screenshots.
// It builds and tests on Linux and macOS.
let package = Package(
    name: "DadBodCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DadBodCore", targets: ["DadBodCore"])
    ],
    targets: [
        .target(name: "DadBodCore"),
        .testTarget(name: "DadBodCoreTests", dependencies: ["DadBodCore"])
    ]
)
