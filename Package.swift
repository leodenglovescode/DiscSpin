// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DiscSpin",
    platforms: [.macOS(.v10_15)],
    targets: [
        .executableTarget(name: "DiscSpin"),
        .testTarget(name: "DiscSpinTests", dependencies: ["DiscSpin"])
    ],
    swiftLanguageModes: [.v6]
)
