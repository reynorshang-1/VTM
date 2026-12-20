#!/usr/bin/env bash
# Fetch only the two iPhoneOS frameworks referenced by VTM.xcodeproj.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Frameworks
for name in whisper onnxruntime; do
  if [[ -e Frameworks/$name.framework ]]; then
    echo "Refusing to replace Frameworks/$name.framework. Use a clean checkout." >&2
    exit 1
  fi
done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

(
  cd "$tmp"
  curl --fail --silent --show-error --location --retry 3 \
    https://github.com/ggml-org/whisper.cpp/releases/download/v1.8.3/whisper-v1.8.3-xcframework.zip -o whisper.zip
  curl --fail --silent --show-error --location --retry 3 \
    https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.26.0/microsoft.ml.onnxruntime.1.26.0.nupkg -o ort.nupkg
  shasum -a 256 -c - <<'SHA256'
a970006f256c8e689bc79e73f7fa7ddb8c1ed2703ad43ee48eb545b5bb6de6af  whisper.zip
50cc3772668f04b8373ad65a36793f94699bc4e818f6e691fc68f1578c38ce42  ort.nupkg
SHA256
  unzip -q whisper.zip 'build-apple/whisper.xcframework/ios-arm64/whisper.framework/*'
  unzip -p ort.nupkg runtimes/ios/native/onnxruntime.xcframework.zip > ios.zip
  unzip -q ios.zip 'onnxruntime.xcframework/ios-arm64/onnxruntime.framework/*'
)
whisper="$tmp/build-apple/whisper.xcframework/ios-arm64/whisper.framework"
ort="$tmp/onnxruntime.xcframework/ios-arm64/onnxruntime.framework"
test -s "$whisper/whisper"
test -s "$ort/onnxruntime"
grep -q carry_initial_prompt "$whisper/Headers/whisper.h"
cmp VTM/Services/ONNXRuntime/onnxruntime_c_api.h "$ort/Headers/onnxruntime_c_api.h"
cp -R "$whisper" "$ort" Frameworks/
