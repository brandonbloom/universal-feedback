// swift-tools-version: 6.2
import PackageDescription

// From apps/ios, run swift run swiftbook test --device iphone --record never.
// Use --record all to update both appearances, then review the PNGs.
// SwiftBook links the same views as the app into its iPhone preview host.
// The shipping app and its deployment target are defined in project.yml.
let package = Package(
    name: "Feedback",
    platforms: [.iOS("27.0")],
    products: [.library(name: "Feedback", targets: ["Feedback"])],
    dependencies: [
        .package(path: "../../swift"),
        .package(url: "https://github.com/brandonbloom/SwiftBook.git", exact: "0.9.2"),
    ],
    targets: [
        .target(name: "Feedback", dependencies: [
            .product(name: "UFB", package: "swift"),
            .product(name: "UFBUI", package: "swift"),
            .product(name: "SwiftBook", package: "SwiftBook"),
        ], path: ".", exclude: ["App/Assets.xcassets", "Tests", "Share", "AppGroup.entitlements", "project.yml"],
            sources: ["App", "PreviewSupport"], swiftSettings: [.swiftLanguageMode(.v5)])
    ])
