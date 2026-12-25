// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "UFB",
    platforms: [.iOS(.v15), .macOS(.v12), .tvOS(.v15)],
    products: [
        .library(name: "UFB", targets: ["UFB"]),
        .library(name: "UFBTV", targets: ["UFBTV"]),
    ],
    targets: [
        .target(name: "CUFB", linkerSettings: [
            .linkedLibrary("z"),
            .linkedLibrary("crypto", .when(platforms: [.linux])),
        ]),
        .target(name: "UFB", dependencies: ["CUFB"]),
        .target(name: "UFBTV", dependencies: ["UFB"]),
        .testTarget(name: "UFBTests", dependencies: ["UFB"]),
        .testTarget(name: "UFBTVTests", dependencies: ["UFBTV"]),
    ])
