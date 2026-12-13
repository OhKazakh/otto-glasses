#!/bin/bash
# Fetches Otto's on-device voice (model, two libraries, one wrapper file) into ios/.
# None of it is committed. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."
cache="$HOME/.otto/tts/download"
vendor="ios/OttoVoice/Vendor"
mkdir -p "$cache/ios" "$vendor" ios/OttoVoice/Sources/SherpaOnnx

fetch() { # url file sha256
  [ -f "$2" ] || curl -fsSL -o "$2" "$1"
  echo "$3  $2" | shasum -a 256 -c --quiet || { echo "Checksum mismatch: $2 (delete it and retry)"; exit 1; }
}

model=sherpa-onnx-supertonic-3-tts-int8-2026-05-11
sherpa=sherpa-onnx-v2.0.4-ios-static.xcframework.zip
ort=onnxruntime-ios-static-xcframework-1.28.2.xcframework.zip

fetch "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/$model.tar.bz2" \
  "$cache/$model.tar.bz2" 82fa96f91c4ef8abaae3a14a3f4153facf88bed821d1f7331cec2700f432c427
fetch "https://github.com/k2-fsa/sherpa-onnx/releases/download/xcframework/$sherpa" \
  "$cache/ios/$sherpa" 4a4e58ea56acfb240003cb2fcf15c88117b3afbc75e779ab7fa12c7a005c8979
fetch "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.28.2/$ort" \
  "$cache/ios/$ort" 2c2299acbb461d26d4bac4bc85985d40e7c7177ed6072703ae0846d88b0b4599
fetch "https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/v2.0.4/swift-api-examples/SherpaOnnx.swift" \
  ios/OttoVoice/Sources/SherpaOnnx/SherpaOnnx.swift 203da61d6d6ebf74a912a656e29064eea6a76c46e95be23da0ad65f528a7c63f

rm -rf "$vendor/sherpa-onnx.xcframework" "$vendor/onnxruntime.xcframework" "$vendor/supertonic"
unzip -q "$cache/ios/$sherpa" -d "$vendor"
unzip -q "$cache/ios/$ort" -d "$vendor"
tar -xjf "$cache/$model.tar.bz2" -C "$vendor"
mv "$vendor/$model" "$vendor/supertonic"
echo "Voice files are in place. Next: cd ios && xcodegen generate"
