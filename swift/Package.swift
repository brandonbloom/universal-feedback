// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "UFB",
    platforms: [.iOS(.v17), .macOS(.v14), .tvOS(.v15)],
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

#if !os(Linux)
// The form for iPhone, iPad and Mac. UFB's own apps use its parts too.
package.products.append(.library(name: "UFBUI", targets: ["UFBUI"]))
package.targets += [
    .target(name: "UFBUI", dependencies: ["UFB"]),
    .testTarget(name: "UFBUITests", dependencies: ["UFBUI"]),
]
#endif
