#!/bin/sh
# Builds dist/Leech.app. Both the app's version and Blood's come from package.blood.
# The app is not sandboxed: it runs yt-dlp and ffmpeg as child processes and downloads its helper.
set -eu
cd "$(dirname "$0")/.."

PATH="$PATH:$HOME/.blood/bin"
command -v blood >/dev/null || { echo "Blood is not installed (expected in ~/.blood/bin)." >&2; exit 1; }

version=$(sed -n 's/^    version: "\(.*\)"$/\1/p' package.blood)
[ -n "$version" ] || { echo "No version found in package.blood." >&2; exit 1; }

mkdir -p build
# A fresh clone has none of the packages in package.lock yet.
blood pkg fetch
blood build --release -o build/leech

app=dist/Leech.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp build/leech "$app/Contents/MacOS/leech"
cp assets/icon.icns "$app/Contents/Resources/"
cp assets/Info.plist "$app/Contents/"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"

# Ad-hoc: seals the bundle, but names no developer.
codesign -s - --force --deep "$app"
codesign --verify --strict "$app"
echo "$app $version"
