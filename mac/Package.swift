// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "LocalDictate",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../LocalDictateiOS/Core")],
    targets: [
        .executableTarget(
            name: "LocalDictate",
            dependencies: [
                .product(name: "DictateCore", package: "Core"),
                .product(name: "DictateEngine", package: "Core"),
            ],
            path: "Sources/LocalDictate")
    ],
    swiftLanguageModes: [.v5]
)
