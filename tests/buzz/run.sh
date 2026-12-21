#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Sources/BuzzSmoke"
cp "$root/VTM/Services/SoraniRecognizer.swift" "$root/tests/buzz/Smoke.swift" "$work/Sources/BuzzSmoke/"
cat > "$work/Package.swift" <<'SWIFT'
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VTMBuzzSmoke",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift", revision: "a2e6e622cb6d26dda8df9f3182bd72575432e655")
    ],
    targets: [.executableTarget(name: "BuzzSmoke", dependencies: [
        .product(name: "WhisperKit", package: "argmax-oss-swift")
    ])],
    swiftLanguageModes: [.v5]
)
SWIFT
cp "$root/VTM.xcworkspace/xcshareddata/swiftpm/Package.resolved" "$work/Package.resolved"
swift build --package-path "$work" --disable-automatic-resolution -c release --product BuzzSmoke
sandbox-exec -p '(version 1) (allow default) (deny network*)' \
  "$work/.build/release/BuzzSmoke" "$1"
