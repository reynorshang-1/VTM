#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
frameworks_dir="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

qwen="$root/VTM/Services/Qwen"
xcrun clang -std=c17 -O2 -Werror -F "$frameworks_dir" -c "$qwen/VTMQwen.c" -o "$work/qwen.o"
xcrun swiftc -O -swift-version 5 -parse-as-library \
  -import-objc-header "$qwen/VTMQwen.h" \
  -F "$frameworks_dir" -framework llama -lc++ -framework Foundation -framework Accelerate -framework Metal \
  -Xlinker -rpath -Xlinker "$frameworks_dir" \
  "$qwen/QwenTranslation.swift" "$root/tests/qwen/Smoke.swift" "$work/qwen.o" -o "$work/qwen-smoke"

# Fetch the pinned public asset once, after the native smoke program builds.
file="$work/qwen3.5-2b-sorani-q4_k_m.gguf"
curl --fail --silent --show-error --location --connect-timeout 20 --max-time 420 \
  --proto '=https' --proto-redir '=https' \
  https://huggingface.co/SoftMaxRD/Qwen3.5-2B-Kurdish-Sorani/resolve/2674a8980b5061b2fa7a838312f8f5e883b7b7f3/gguf/qwen3.5-2b-sorani-q4_k_m.gguf \
  -o "$file"
printf '%s  %s\n' '200ef60d0ebf9f76fb1fd94b555dcf3153784b0ce34573cc04df2ea03cce6b56' "$file" | shasum -a 256 -c -
sandbox-exec -p '(version 1) (allow default) (deny network*)' "$work/qwen-smoke" "$file"
