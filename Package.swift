// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DiscSpin",
    platforms: [.macOS(.v10_15)],
    dependencies: [.package(url: "https://github.com/jpsim/Yams.git", from: "6.2.2")],
    targets: [
        .target(name: "CHDCD", exclude: ["hdcd_tables.c"]),
        .executableTarget(name: "DiscSpin", dependencies: ["CHDCD", .product(name: "Yams", package: "Yams")]),
        .testTarget(name: "DiscSpinTests", dependencies: ["DiscSpin"])
    ],
    swiftLanguageModes: [.v6]
)
