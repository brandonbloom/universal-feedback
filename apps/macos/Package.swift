// swift-tools-version: 5.9
import PackageDescription

let snapshots = Context.environment["UFB_SWIFTBOOK"] == "1"
let package = Package(
    name: "Feedback",
    platforms: [snapshots ? .macOS("27.0") : .macOS(.v14)],
    dependencies: [.package(path: "../../swift"), .package(path: "../../cli")] + (snapshots ? [
        .package(url: "https://github.com/brandonbloom/SwiftBook.git", exact: "0.9.2")
    ] : []),
    targets: [
        .executableTarget(name: "Feedback", dependencies: [.product(name: "UFB", package: "swift"),
                                                          .product(name: "UFBUI", package: "swift"),
                                                          .product(name: "UFBCommands", package: "cli")],
                          resources: [.copy("FeedbackMark.pdf")]),
        .testTarget(name: "FeedbackTests", dependencies: ["Feedback"])
    ] + (snapshots ? [
        .testTarget(
            name: "FeedbackSnapshots",
            dependencies: ["Feedback", .product(name: "SwiftBookTesting", package: "SwiftBook")],
            path: "PreviewTests"
        )
    ] : [])
)
