// swift-tools-version: 5.9
// The `ufb` command. It is a package of its own, so apps that use the Swift SDK don't get its dependency.
import PackageDescription

let package = Package(
    name: "cli",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UFBCommands", targets: ["UFBCommands"]),
        .executable(name: "ufb", targets: ["ufb"]),
    ],
    dependencies: [
        .package(path: "../swift"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.8.2"),
    ],
    targets: [
        .target(name: "UFBCommands", dependencies: [
            .product(name: "UFB", package: "swift"),
            .product(name: "ArgumentParser", package: "swift-argument-parser"),
        ]),
        .executableTarget(name: "ufb", dependencies: ["UFBCommands"]),
        .testTarget(name: "UFBCommandsTests", dependencies: ["UFBCommands"]),
    ])
