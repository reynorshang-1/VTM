#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
tokenizer="$temp/tokenizer.json"
curl --fail --silent --show-error --location --max-time 90 \
  https://huggingface.co/Xenova/nllb-200-distilled-600M/resolve/261c31d1a5732c67cdd16d80e8d6088507c7ccea/tokenizer.json -o "$tokenizer"
printf '%s  %s\n' 8ac789ad7dabea44d41537822d48c516ba358374c51813e2cba78c006e150c94 "$tokenizer" | shasum -a 256 -c -
swiftc -swift-version 5 -default-isolation MainActor \
  "$root/VTM/Services/Translation/NLLBTokenizer.swift" "$root/tests/nllb/main.swift" \
  -o "$temp/tokenizer-test"
"$temp/tokenizer-test" "$tokenizer"
