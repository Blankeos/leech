#!/bin/sh
# Builds the app and packs it for a release: dist/Leech-aarch64-apple-darwin.zip and .sha256.
set -eu
cd "$(dirname "$0")/.."

scripts/bundle.sh
zip=Leech-aarch64-apple-darwin.zip
rm -f "dist/$zip" "dist/$zip.sha256"
ditto -c -k --keepParent dist/Leech.app "dist/$zip"
(cd dist && shasum -a 256 "$zip" | tee "$zip.sha256")
