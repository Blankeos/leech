#!/bin/sh
# Redraws assets/icon.icns and docs/icon.png from scripts/icon.swift. Needs only what a Mac ships with.
set -eu
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
swift scripts/icon.swift "$work" 16 32 64 128 256 512 1024

set_dir="$work/icon.iconset"
mkdir "$set_dir"
for size in 16 32 128 256 512; do
  cp "$work/icon_$size.png" "$set_dir/icon_${size}x${size}.png"
  cp "$work/icon_$((size * 2)).png" "$set_dir/icon_${size}x${size}@2x.png"
done

mkdir -p assets docs
iconutil -c icns "$set_dir" -o assets/icon.icns
cp "$work/icon_256.png" docs/icon.png
ls -l assets/icon.icns docs/icon.png
