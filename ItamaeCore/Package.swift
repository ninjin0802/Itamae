// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ItamaeCore",
    platforms: [.macOS(.v26)],
    products: [.library(name: "ItamaeCore", targets: ["ItamaeCore"])],
    targets: [
        .target(name: "ItamaeCore"),
        .testTarget(name: "ItamaeCoreTests", dependencies: ["ItamaeCore"]),
    ]
)
