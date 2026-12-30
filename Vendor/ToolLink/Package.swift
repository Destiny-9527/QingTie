// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ToolLink",
    platforms: [.macOS(.v14)],
    products: [.library(name: "ToolLinkKit", type: .static, targets: ["ToolLinkKit"])],
    targets: [
        .target(name: "ToolLinkKit")
    ]
)
