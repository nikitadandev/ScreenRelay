#!/bin/bash
set -euo pipefail
src="$(cd "$(dirname "$0")"/.. && pwd)"
out="${BUILD_DIR:-$PWD/work/virtual}"
mkdir -p "$out/cache"
clang -fobjc-arc -mmacosx-version-min=14.0 -O2 -c "$src/Source/Monitor.m" -o "$out/Monitor.o"
swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$out/cache" \
    -import-objc-header "$src/Source/Monitor.h" "$out/Monitor.o" "$src/Source/VirtualDesktop.swift" "$src/Tests/VirtualTests.swift" -o "$out/display-test"
