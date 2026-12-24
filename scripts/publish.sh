#!/bin/sh
# Tests and builds the tagged version that is checked out, and publishes it as a GitHub release.
# The Release workflow runs this. Run it yourself when GitHub has no Mac runner free: the
# Homebrew workflow then starts on its own. Needs gh, signed in with access to the repo.
set -eu
cd "$(dirname "$0")/.."

repo=Blankeos/leech
version=$(sed -n 's/^    version: "\(.*\)"$/\1/p' package.blood)
tag=v$version
zip=Leech-aarch64-apple-darwin.zip

[ -z "$(git status --porcelain)" ] || { echo "Uncommitted changes." >&2; exit 1; }
[ "$(git describe --tags --exact-match 2>/dev/null)" = "$tag" ] || { echo "Check out $tag first." >&2; exit 1; }
if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then echo "$tag is already published."; exit 0; fi

PATH="$PATH:$HOME/.blood/bin"
blood pkg fetch
blood test
scripts/package.sh
awk -v v="$version" '/^## /{on=($2==v);next} on' CHANGELOG.md > dist/notes.md
gh release create "$tag" "dist/$zip" "dist/$zip.sha256" --repo "$repo" --verify-tag --title "$version" --notes-file dist/notes.md
[ -z "${GITHUB_OUTPUT:-}" ] || echo "published=true" >> "$GITHUB_OUTPUT"
