// swift-tools-version:6.4
import PackageDescription

let package = Package(
    name: "Nitrate",
    platforms: [.macOS("27.0")],
    dependencies: [.package(url: "https://github.com/modelcontextprotocol/swift-sdk", exact: "1.0.0")],
    targets: [
        .executableTarget(
            name: "Nitrate",
            dependencies: [.product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "NitrateTests", dependencies: ["Nitrate"]),
    ]
)
