#!/bin/bash
# Builds a standalone macOS .app with Apple frameworks, optionally embedding the TV installer.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
out="${MAC_OUT:-$src/../ScreenRelay.app}"
build="${BUILD_DIR:-$PWD/work/mac-build}"
apk="${APK_OUT:-$src/../ScreenRelay-TV.apk}"
mkdir -p "$build/cache" "$(dirname "$out")"
tmp="$(mktemp -d "$build/app.XXXXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
app="$tmp/ScreenRelay.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
clang -fobjc-arc -mmacosx-version-min=14.0 -O2 -c "$src/Source/Monitor.m" -o "$tmp/Monitor.o"
swiftc -O -whole-module-optimization -swift-version 5 -parse-as-library \
    -module-cache-path "$build/cache" -target "$(uname -m)-apple-macosx14.0" \
    -import-objc-header "$src/Source/Monitor.h" "$tmp/Monitor.o" "$src/Source/"*.swift -o "$app/Contents/MacOS/ScreenRelay"
cp "$src/Info.plist" "$app/Contents/Info.plist"
cp "$src/Resources/ScreenRelay.icns" "$app/Contents/Resources/"
if [[ -f "$apk" ]]; then cp "$apk" "$app/Contents/Resources/ScreenRelay-TV.apk"; fi
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
if [[ -e "$out" ]]; then
    if [[ ! -f "$out/Contents/Info.plist" ]] || [[ "$(plutil -extract CFBundleIdentifier raw "$out/Contents/Info.plist")" != "local.screenrelay.mac" ]]; then
        echo 'Укажите свободный путь MAC_OUT для сборки.' >&2
        exit 1
    fi
    mv "$out" "$tmp/old.app"
fi
mv "$app" "$out"
printf 'Готово: %s\n' "$out"
