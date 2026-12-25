// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FanControl",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FanControl", targets: ["FanControl"]),
    ],
    targets: [
        .target(
            name: "CSMC",
            path: "Sources/CSMC",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "FanControl",
            dependencies: ["CSMC"],
            path: "Sources/FanControl"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
