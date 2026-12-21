// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AmanMacApp",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "AmanMacApp", targets: ["AmanMacApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/gonzalezreal/swift-markdown-ui", from: "2.4.1"),
        .package(url: "https://github.com/apple/coreai-models", branch: "main")
    ],
    targets: [
        .executableTarget(
            name: "AmanMacApp",
            dependencies: [
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
                .product(name: "CoreAILM", package: "coreai-models")
            ]
        ),
        .testTarget(name: "AmanMacAppTests", dependencies: ["AmanMacApp"])
    ]
)
