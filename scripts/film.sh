#!/usr/bin/env bash
# Renders the demo film to docs/leech.mp4: frames from `leech --film`, a second at a time so the
# stills never pile up on disk, joined by ffmpeg.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/.blood/bin"

out="${1:-docs/leech.mp4}"
frames=480
step=30
work="$(mktemp -d)"
trap 'rm -r "$work"' EXIT

blood build --release -o build/leech
: > "$work/list.txt"
for ((from = 0; from < frames; from += step)); do
    mkdir "$work/part"
    ./build/leech --film "$work/part" "$from" "$step"
    piece="$work/$(printf '%04d' "$from").mp4"
    ffmpeg -v error -y -framerate 30 -pattern_type glob -i "$work/part/f*.png" \
        -vf "scale=1380:-2:flags=lanczos" -c:v libx264 -crf 20 -preset slow -pix_fmt yuv420p "$piece"
    echo "file '$piece'" >> "$work/list.txt"
    rm -r "$work/part"
done
ffmpeg -v error -y -f concat -safe 0 -i "$work/list.txt" -c copy -movflags +faststart "$out"
echo "$out"
