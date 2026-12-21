// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "UFB",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "UFB", targets: ["UFB"])],
    targets: [
        .target(name: "CUFB", linkerSettings: [
            .linkedLibrary("z"),
            .linkedLibrary("crypto", .when(platforms: [.linux])),
        ]),
        .target(name: "UFB", dependencies: ["CUFB"]),
        .testTarget(name: "UFBTests", dependencies: ["UFB"]),
    ])
