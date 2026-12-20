// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "UFB", platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "UFB", targets: ["UFB"])],
    targets: [.target(name:"UFB"), .testTarget(name:"UFBTests", dependencies:["UFB"])])
