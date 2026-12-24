#!/usr/bin/env bash
# Renders the promo film to dist/leech-promo.mp4. The stills and footage come from the app itself.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/.blood/bin"

out="${1:-dist/leech-promo.mp4}"
work="$(mktemp -d)"
trap 'rm -r "$work"' EXIT
mkdir -p "$(dirname "$out")" "$work/film"

blood build --release -o build/leech
sips -s format png -Z 1024 assets/icon.icns --out "$work/logo.png" > /dev/null

# Only the stretch of footage the film shows, a second and a third at a time so the big stills never pile up.
for ((from = 200; from < 400; from += 40)); do
    mkdir "$work/part"
    ./build/leech --film "$work/part" "$from" 40
    ffmpeg -v error -y -start_number "$from" -i "$work/part/f%03d.png" \
        -vf "scale=1840:-2:flags=lanczos" -q:v 2 -start_number "$from" "$work/film/f%03d.jpg"
    rm -r "$work/part"
done

python3 promo/sound.py "$work/sound.wav"
node promo/render.mjs "$work" "$out" "$work/sound.wav"
