#!/usr/bin/env bash
set -euo pipefail

destination="$1"
platform="$2"
case "$platform" in
  ios-arm64|macos-arm64_x86_64) ;;
  *) printf 'Unsupported llama framework slice: %s\n' "$platform" >&2; exit 1 ;;
esac

mkdir -p "$destination"
if [[ -e "$destination/llama.framework" ]]; then
  printf 'Existing llama.framework at %s. Keep it or use a clean destination.\n' "$destination" >&2
  exit 1
fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
(
  cd "$tmp"
  curl --fail --silent --show-error --location --max-time 90 \
    https://github.com/ggml-org/llama.cpp/releases/download/b13171/llama-b13171-xcframework.zip \
    -o llama.zip
  echo '63ce4af225bd12da9bfde5afe81bcb4e98c9e18a7d8ca6781e8dbc978870a271  llama.zip' | shasum -a 256 -c -
  unzip -q llama.zip "build-apple/llama.xcframework/$platform/llama.framework/*"
)
cp -R "$tmp/build-apple/llama.xcframework/$platform/llama.framework" "$destination/"
