// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LogicProMCP",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "LogicProMCP", targets: ["LogicProMCP"]),
        // Lists the same tools on Linux so directories like Glama can inspect them.
        .executable(name: "logic-pro-mcp-listing", targets: ["LogicProMCPListing"]),
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", from: "0.12.1"),
    ],
    targets: [
        .target(
            name: "LogicProCatalog",
            dependencies: [
                .product(name: "MCP", package: "swift-sdk"),
            ],
            path: "Sources/LogicProCatalog"
        ),
        .executableTarget(
            name: "LogicProMCP",
            dependencies: [
                "LogicProCatalog",
                .product(name: "MCP", package: "swift-sdk"),
            ],
            path: "Sources/LogicProMCP",
            linkerSettings: [
                .linkedFramework("CoreMIDI"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
            ]
        ),
        .executableTarget(
            name: "LogicProMCPListing",
            dependencies: [
                "LogicProCatalog",
                .product(name: "MCP", package: "swift-sdk"),
            ],
            path: "Sources/LogicProMCPListing"
        ),
        .testTarget(
            name: "LogicProMCPTests",
            dependencies: ["LogicProMCP", "LogicProCatalog"],
            path: "Tests/LogicProMCPTests"
        ),
    ]
)
