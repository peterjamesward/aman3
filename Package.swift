// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AmanMacApp",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "AmanMacApp", targets: ["AmanMacApp"])
    ],
    targets: [
        .executableTarget(name: "AmanMacApp"),
        .testTarget(name: "AmanMacAppTests", dependencies: ["AmanMacApp"])
    ]
)
