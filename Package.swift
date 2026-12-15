// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "OpenSCADViewer",
  platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(name: "Viewer"),
    .testTarget(name: "ViewerTests", dependencies: ["Viewer"]),
  ]
)
