#!/bin/sh
set -eu
project=$(cd "$(dirname "$0")/.." && pwd)
build=${1:-"$project/build"}
mkdir -p "$build"
build=$(cd "$build" && pwd)
app="$build/Polarwerte.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
for architecture in arm64 x86_64; do
    swiftc -module-cache-path "$build/cache" -swift-version 5 -O \
        -target "$architecture-apple-macosx14.0" "$project"/Sources/*.swift \
        -o "$build/Polarwerte-$architecture"
done
lipo -create "$build/Polarwerte-arm64" "$build/Polarwerte-x86_64" -output "$app/Contents/MacOS/Polarwerte"
cp "$project/Resources/Info-macOS.plist" "$app/Contents/Info.plist"
cp "$project/Resources/Polarwerte.icns" "$app/Contents/Resources/Polarwerte.icns"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
