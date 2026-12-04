// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "scrobbler-mcp",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(
            name: "scrobbler-mcp",
            targets: ["ScrobblerMCP"]),
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", from: "0.12.1"),
        .package(url: "https://github.com/tfmart/ScrobbleKit", from: "2.0.1"),
        .package(url: "https://github.com/apple/swift-docc-plugin", from: "1.0.0")
    ],
    targets: [
        .executableTarget(
            name: "ScrobblerMCP",
            dependencies: [
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "ScrobbleKit", package: "ScrobbleKit")
            ]),
        .testTarget(
            name: "ScrobblerMCPTests",
            dependencies: ["ScrobblerMCP"]),
    ]
)
