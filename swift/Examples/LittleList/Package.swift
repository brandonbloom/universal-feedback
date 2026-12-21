// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LittleList",
    platforms: [.macOS(.v12)],
    dependencies: [.package(path: "../..")],
    targets: [
        .executableTarget(
            name: "LittleList",
            dependencies: [.product(name: "UFB", package: "swift")],
            path: "Sources")
    ])
