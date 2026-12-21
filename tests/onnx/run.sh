#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
cd "$test_dir"
curl -fsSL --max-time 60 \
  https://github.com/microsoft/onnxruntime/releases/download/v1.26.0/onnxruntime-osx-arm64-1.26.0.tgz \
  -o onnxruntime.tgz
echo '7a1280bbb1701ea514f71828765237e7896e0f2e1cd332f1f70dbd5c3e33aca3  onnxruntime.tgz' | shasum -a 256 -c -
tar -xzf onnxruntime.tgz
runtime="$test_dir/onnxruntime-osx-arm64-1.26.0"
wrapper="$root/VTM/Services/ONNXRuntime"
objects=()
for source in "$wrapper"/*.mm; do
  object="$test_dir/$(basename "$source" .mm).o"
  xcrun clang++ -O2 -std=c++20 -fobjc-arc -I "$wrapper/include" -c "$source" -o "$object"
  objects+=("$object")
done
xcrun swiftc -O -swift-version 5 -parse-as-library \
  -import-objc-header "$root/VTM/VTM-Bridging-Header.h" -Xcc -I -Xcc "$wrapper/include" \
  "$root/VTM/Services/Translation/TranslationEngine.swift" \
  "$root/VTM/Services/Translation/NLLBTranslator.swift" \
  "$root/VTM/Services/Translation/NLLBTokenizer.swift" \
  "$root/tests/onnx/Smoke.swift" \
  "${objects[@]}" -lc++ -framework Foundation -L "$runtime/lib" -lonnxruntime \
  -Xlinker -rpath -Xlinker "$runtime/lib" -o nllb-smoke

base=https://huggingface.co/Xenova/nllb-200-distilled-600M/resolve/261c31d1a5732c67cdd16d80e8d6088507c7ccea
curl -fsSL --max-time 240 "$base/onnx/encoder_model_quantized.onnx" -o encoder_model_quantized.onnx
curl -fsSL --max-time 240 "$base/onnx/decoder_model_merged_quantized.onnx" -o decoder_model_merged_quantized.onnx
curl -fsSL --max-time 90 "$base/tokenizer.json" -o tokenizer.json
shasum -a 256 -c - <<'SHA256'
5cde664eacba07a62f198857ec6c06e09572b1ebb77c8137f1fa99ac604a3a28  encoder_model_quantized.onnx
dd66608c2a4194e78f95548fa0e64f24302303698c5b09fa8e1f9e16ec00676b  decoder_model_merged_quantized.onnx
8ac789ad7dabea44d41537822d48c516ba358374c51813e2cba78c006e150c94  tokenizer.json
SHA256
sandbox-exec -p '(version 1) (allow default) (deny network*)' "$test_dir/nllb-smoke" "$test_dir"
