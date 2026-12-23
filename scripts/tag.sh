#!/usr/bin/env bash

# Bumps the version, adds it to CHANGELOG.md, commits and tags. Needs git-cliff.
# Nothing is pushed: the last line printed is the command that does it.
#
#   just tag            patch
#   just tag minor

set -euo pipefail
cd "$(dirname "$0")/.."

if [ -n "$(git status --porcelain)" ]; then
    echo "❗ Please commit all changes before bumping the version."
    exit 1
fi

branch="$(git branch --show-current)"
if [ "$branch" != "main" ]; then
    echo "❗ Tag from main (currently on '${branch:-detached HEAD}')."
    exit 1
fi

if git remote get-url origin >/dev/null 2>&1; then
    echo "🩸 Fetching origin/main..."
    git fetch --quiet --tags origin main
    if ! git merge-base --is-ancestor origin/main HEAD; then
        echo "❗ local main is behind or has diverged from origin/main. Pull/rebase first."
        exit 1
    fi
fi

command -v git-cliff >/dev/null || { echo "❗ git-cliff is not installed (brew install git-cliff)."; exit 1; }

# The version lives once, in package.blood.
NAME="leech"
CURRENT=$(sed -n 's/^    version: "\(.*\)"$/\1/p' package.blood)
if [[ ! "$CURRENT" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "❗ No x.y.z version found in package.blood."
    exit 1
fi
IFS=. read -r MAJOR MINOR PATCH <<<"$CURRENT"

BUMP="${1:-patch}"
case "$BUMP" in
    patch) NEW="$MAJOR.$MINOR.$((PATCH + 1))" ;;
    minor) NEW="$MAJOR.$((MINOR + 1)).0" ;;
    major) NEW="$((MAJOR + 1)).0.0" ;;
    *) echo "Usage: just tag [patch|minor|major]"; exit 1 ;;
esac

if git rev-parse -q --verify "refs/tags/v$NEW" >/dev/null; then
    echo "❗ v$NEW is already tagged."
    exit 1
fi

echo "🩸 Would tag $NAME $CURRENT -> $NEW"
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

echo "🩸 Committing and tagging v$NEW..."
git add package.blood CHANGELOG.md
git commit -m "release: $NAME v$NEW"
git tag "v$NEW"

echo "🩸 Tagged v$NEW. To publish it: git push --atomic origin main v$NEW"
