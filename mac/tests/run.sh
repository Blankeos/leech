#!/bin/sh
# Builds the glue test into a throwaway folder, with the app's own warning flags, and runs it.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
clang -fobjc-arc -Wall -Wextra -Werror \
    "$here/glue_test.m" "$here/../net.m" "$here/../shell.m" \
    -framework AppKit -framework AVFAudio -framework Metal -framework UserNotifications \
    -o "$out/glue_test"
"$out/glue_test" "$@"
