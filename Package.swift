// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "PageSpace",
  platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(name: "PageSpace"),
    .testTarget(name: "PageSpaceTests", dependencies: ["PageSpace"]),
  ]
)
