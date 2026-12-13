// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "OttoCore",
  platforms: [.iOS(.v26), .macOS(.v26)],
  products: [.library(name: "OttoCore", targets: ["OttoCore"])],
  targets: [
    .target(name: "OttoCore"),
    .testTarget(name: "OttoCoreTests", dependencies: ["OttoCore"]),
  ]
)
