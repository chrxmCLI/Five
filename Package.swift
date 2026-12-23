// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReadMobileKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "ReadCore", targets: ["ReadCore"])],
    targets: [
        .target(name: "ReadCore", resources: [.process("Resources")]),
        .testTarget(name: "ReadCoreTests", dependencies: ["ReadCore"])
    ]
)
