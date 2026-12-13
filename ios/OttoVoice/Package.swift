// swift-tools-version: 5.9
import PackageDescription

// The files under Vendor/ and Sources/SherpaOnnx/ are fetched by scripts/setup-voice.sh.
let package = Package(
  name: "OttoVoice",
  platforms: [.iOS(.v17)],
  products: [.library(name: "OttoVoice", targets: ["OttoVoice"])],
  targets: [
    .binaryTarget(name: "SherpaOnnxC", path: "Vendor/sherpa-onnx.xcframework"),
    .binaryTarget(name: "onnxruntime", path: "Vendor/onnxruntime.xcframework"),
    .target(name: "SherpaOnnx", dependencies: ["SherpaOnnxC", "onnxruntime"],
            linkerSettings: [.linkedLibrary("c++")]),
    .target(name: "OttoVoice", dependencies: ["SherpaOnnx"]),
  ]
)
