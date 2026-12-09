// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LocalDictate",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "LocalDictate", path: "Sources/LocalDictate")
    ],
    swiftLanguageVersions: [.v5]
)
