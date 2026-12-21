// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AmanMacApp",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "AmanMacApp", targets: ["AmanMacApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/gonzalezreal/swift-markdown-ui", from: "2.4.1")
    ],
    targets: [
        .executableTarget(
            name: "AmanMacApp",
            dependencies: [
                .product(name: "MarkdownUI", package: "swift-markdown-ui")
            ]
        ),
        .testTarget(name: "AmanMacAppTests", dependencies: ["AmanMacApp"])
    ]
)
