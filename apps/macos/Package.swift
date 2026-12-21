// swift-tools-version: 5.9
import PackageDescription

let snapshots = Context.environment["UFB_SWIFTBOOK"] == "1"
let package = Package(
    name: "Feedback",
    platforms: [snapshots ? .macOS("27.0") : .macOS(.v14)],
    dependencies: [.package(path: "../../swift")],
    targets: [
        .executableTarget(name: "Feedback", dependencies: [.product(name: "UFB", package: "swift")]),
        .testTarget(name: "FeedbackTests", dependencies: ["Feedback"])
    ]
)

if snapshots {
    package.dependencies.append(.package(url: "https://github.com/brandonbloom/SwiftBook.git", exact: "0.9.2"))
    package.targets.append(.testTarget(
        name: "FeedbackSnapshots",
        dependencies: ["Feedback", .product(name: "SwiftBookTesting", package: "SwiftBook")],
        path: "PreviewTests"
    ))
}
