// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DannyFantom",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DannyFantom", targets: ["DannyFantom"]),
    ],
    targets: [
        .target(
            name: "CSMC",
            path: "Sources/CSMC",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "DannyFantom",
            dependencies: ["CSMC"],
            path: "Sources/DannyFantom"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
