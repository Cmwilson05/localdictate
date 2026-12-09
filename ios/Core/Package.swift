// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DictateCore",
    platforms: [.iOS("26.0"), .macOS("15.0")],
    products: [
        .library(name: "DictateCore", targets: ["DictateCore"]),
        .library(name: "DictateEngine", targets: ["DictateEngine"]),
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.6", traits: []),
    ],
    targets: [
        .target(name: "DictateCore"),
        .target(
            name: "DictateEngine",
            dependencies: [
                "DictateCore",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ]
        ),
        .testTarget(name: "DictateCoreTests", dependencies: ["DictateCore"]),
    ],
    swiftLanguageModes: [.v5]
)
