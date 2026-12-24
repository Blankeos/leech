#!/usr/bin/env bash

# Same flow as the other Blankeos CLIs: bumps the version, adds it to CHANGELOG.md, commits, tags
# and pushes. The tag starts the Release workflow, which publishes the app and updates the tap.
#
#   just tag            asks for patch, minor or major
#   just tag patch

set -euo pipefail
cd "$(dirname "$0")/.."

if [ -n "$(git status --porcelain)" ]; then
    echo "❗ Please commit all changes before bumping the version."
    exit 1
fi

branch="$(git branch --show-current)"
if [ "$branch" != "main" ]; then
    echo "❗ Releases must be tagged from main (currently on '${branch:-detached HEAD}')."
    exit 1
fi

echo "🩸 Fetching origin/main..."
git fetch --quiet --tags origin main
if ! git merge-base --is-ancestor origin/main HEAD; then
    echo "❗ local main is behind or has diverged from origin/main. Pull/rebase first."
    exit 1
fi

# The version lives once, in package.blood.
NAME="leech"
CURRENT=$(sed -n 's/^    version: "\(.*\)"$/\1/p' package.blood)
IFS=. read -r MAJOR MINOR PATCH <<<"$CURRENT"

BUMP="${1:-}"
if [ -z "$BUMP" ]; then
    echo "🩸 What kind of change is this for $NAME? (current version is $CURRENT) [patch, minor, major] >"
    read -r BUMP
fi

case "$BUMP" in
    patch) NEW="$MAJOR.$MINOR.$((PATCH + 1))" ;;
    minor) NEW="$MAJOR.$((MINOR + 1)).0" ;;
    major) NEW="$((MAJOR + 1)).0.0" ;;
    *) echo "Please specify patch, minor, or major"; exit 1 ;;
esac

if git rev-parse -q --verify "refs/tags/v$NEW" >/dev/null; then
    echo "❗ v$NEW is already tagged."
    exit 1
fi

echo "🩸 Would tag and push $NAME $CURRENT -> $NEW"
read -p "Proceed? [Y/n] " -r CONFIRM
CONFIRM=${CONFIRM:-y}
if [[ ! "$CONFIRM" =~ ^[Yy]$ ]]; then
    echo "Aborted."
    exit 0
fi

echo "🩸 Running the tests..."
PATH="$PATH:$HOME/.blood/bin"
blood test

echo "🩸 Updating package.blood to version $NEW"
sed -i.bak "s/^    version: \".*\"$/    version: \"$NEW\"/" package.blood
rm package.blood.bak

# A section written by hand (`## x.y.z`) is kept as it is.
if grep -q "^## $NEW\$" CHANGELOG.md; then
    echo "🩸 CHANGELOG.md already has a section for $NEW, keeping it."
else
    echo "🩸 Adding $NEW to CHANGELOG.md..."
    git cliff --unreleased --tag "v$NEW" --prepend CHANGELOG.md
fi

echo "🩸 Committing, tagging and pushing v$NEW..."
git add package.blood CHANGELOG.md
git commit -m "release: $NAME v$NEW"
git tag "v$NEW"
git push --atomic origin main "v$NEW"

echo "🩸 https://github.com/Blankeos/leech/actions"
echo "   No Mac runner free? Run: just publish"
