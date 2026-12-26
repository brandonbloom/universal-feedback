// swift-tools-version: 5.9
// Lets other apps depend on the Swift SDK by this repository's address. SwiftPM only looks for a
// manifest at the root. Development and tests use swift/Package.swift: keep the two in step.
import PackageDescription

let package = Package(
    name: "UFB",
    platforms: [.iOS(.v17), .macOS(.v14), .tvOS(.v15)],
    products: [
        .library(name: "UFB", targets: ["UFB"]),
        .library(name: "UFBTV", targets: ["UFBTV"]),
    ],
    targets: [
        .target(name: "CUFB", path: "swift/Sources/CUFB", linkerSettings: [
            .linkedLibrary("z"),
            .linkedLibrary("crypto", .when(platforms: [.linux])),
        ]),
        .target(name: "UFB", dependencies: ["CUFB"], path: "swift/Sources/UFB"),
        .target(name: "UFBTV", dependencies: ["UFB"], path: "swift/Sources/UFBTV"),
    ])

#if !os(Linux)
package.products.append(.library(name: "UFBUI", targets: ["UFBUI"]))
package.targets.append(.target(name: "UFBUI", dependencies: ["UFB"], path: "swift/Sources/UFBUI"))
#endif
