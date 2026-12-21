#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$1"
mkdir -p "$work"
cd "$work"

curl -fsSL --max-time 60 \
  https://github.com/microsoft/onnxruntime/releases/download/v1.26.0/onnxruntime-osx-arm64-1.26.0.tgz \
  -o onnxruntime.tgz
echo '7a1280bbb1701ea514f71828765237e7896e0f2e1cd332f1f70dbd5c3e33aca3  onnxruntime.tgz' | shasum -a 256 -c -
tar -xzf onnxruntime.tgz
runtime="$work/onnxruntime-osx-arm64-1.26.0"
wrapper="$root/VTM/Services/ONNXRuntime"
services="$root/VTM/Services"
objects=()
for source in "$wrapper"/*.mm; do
  object="$work/$(basename "$source" .mm).o"
  xcrun clang++ -O2 -std=c++20 -fobjc-arc -I "$wrapper/include" -c "$source" -o "$object"
  objects+=("$object")
done

xcrun swiftc -O -swift-version 5 -parse-as-library \
  -import-objc-header "$root/VTM/VTM-Bridging-Header.h" -Xcc -I -Xcc "$wrapper/include" \
  "$services/ModelIntegrity.swift" "$services/SoraniVoiceModel.swift" \
  "$services/VekolTTS.swift" "$services/VekolText.swift" "$root/tests/vekol/Smoke.swift" \
  "${objects[@]}" -lc++ -framework AVFoundation -L "$runtime/lib" -lonnxruntime \
  -Xlinker -rpath -Xlinker "$runtime/lib" -o vekol-smoke
