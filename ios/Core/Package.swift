// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DictateCore",
    platforms: [.iOS("26.0"), .macOS("15.0")],
    products: [
        .library(name: "DictateCore", targets: ["DictateCore"])
    ],
    targets: [
        .target(name: "DictateCore"),
        .testTarget(name: "DictateCoreTests", dependencies: ["DictateCore"]),
    ]
)
