// swift-tools-version:6.4
import PackageDescription

let package = Package(
    name: "Nitrate",
    platforms: [.macOS("27.0")],
    dependencies: [.package(url: "https://github.com/modelcontextprotocol/swift-sdk", exact: "1.0.0")],
    targets: [
        .executableTarget(
            name: "Nitrate",
            dependencies: ["LocalHTTP", .product(name: "MCP", package: "swift-sdk")],
            resources: [.process("Resources")]),
        .target(name: "LocalHTTP"),
        // The command line tools do not find the macros of Swift Testing by themselves.
        .testTarget(
            name: "NitrateTests",
            dependencies: ["Nitrate", "LocalHTTP"],
            resources: [.copy("Scenes")],
            swiftSettings: [
                .unsafeFlags(["-plugin-path", "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"])
            ]),
    ]
)
