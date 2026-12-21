// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Feedback",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../swift")],
    targets: [
        .executableTarget(name: "Feedback", dependencies: [.product(name: "UFB", package: "swift")]),
        .testTarget(name: "FeedbackTests", dependencies: ["Feedback"])
    ]
)
