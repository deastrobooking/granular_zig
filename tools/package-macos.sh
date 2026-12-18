#!/bin/sh
# Build both slices, then re-sign the combined binaries.
set -eu
cd "$(dirname "$0")/.."
sdk=$(xcrun --show-sdk-path)
for arch in aarch64 x86_64; do
    zig build -Doptimize=ReleaseFast -Dtarget="$arch-macos.12.0" -Dmacos-sdk="$sdk" -p "zig-out/$arch"
done
dest=zig-out/universal
mkdir -p "$dest/docs"
for format in clap vst3; do
    bundle="Grain.$format"
    ditto "zig-out/aarch64/$bundle" "$dest/$bundle"
    bin="$bundle/Contents/MacOS/Grain"
    lipo -create "zig-out/aarch64/$bin" "zig-out/x86_64/$bin" -output "$dest/$bin"
    codesign --force --sign - --timestamp=none "$dest/$bundle"
    codesign --verify --strict "$dest/$bundle"
    lipo -info "$dest/$bin"
done
cp README.md LICENSE "$dest/"
cp docs/Grain.png docs/Slices.png docs/feature-roadmap.md docs/feature-upgrades.csv docs/VST3-LICENSE.txt docs/FONT-LICENSE.txt "$dest/docs/"
ditto -c -k --norsrc "$dest" zig-out/Grain-macOS-universal.zip
