#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$1"
mkdir -p "$work" "$work/headers/llama" "$work/bridge"
cd "$work"
revision=88405c1afe4557e6e90e078650d94d61a3a568aa

curl -fsSL --max-time 90 \
  https://github.com/ggml-org/llama.cpp/releases/download/b13171/llama-b13171-bin-ubuntu-x64.tar.gz \
  -o llama.tgz
echo '9dfd06783e12d2d03db426fa77497f380acea847b8b3ce1c24b9d6b11b401e9b  llama.tgz' | sha256sum -c -
tar -xzf llama.tgz
runtime="$work/llama-b13171"
raw="https://raw.githubusercontent.com/ggml-org/llama.cpp/$revision"
curl -fsSL --max-time 30 "$raw/include/llama.h" -o headers/llama/llama.h
for header in ggml.h ggml-alloc.h ggml-backend.h ggml-cpu.h ggml-opt.h gguf.h; do
  curl -fsSL --max-time 30 "$raw/ggml/include/$header" -o "headers/llama/$header"
done

qwen="$root/VTM/Services/Qwen"
cp "$qwen/VTMQwen.h" bridge/
cat > bridge/module.modulemap <<'MODULE'
module VTMQwenBridge {
  header "VTMQwen.h"
  export *
}
MODULE
cc -std=c17 -O2 -Werror -I headers -c "$qwen/VTMQwen.c" -o qwen.o
swiftc -O -swift-version 5 -parse-as-library -I "$work/bridge" \
  "$qwen/QwenTranslation.swift" "$root/tests/qwen/TranslationQuality.swift" "$work/qwen.o" \
  -L "$runtime" -lllama -lggml -lggml-base -lstdc++ \
  -Xlinker -rpath -Xlinker "$runtime" -o "$runtime/qwen-quality"
"$runtime/qwen-quality"
