#!/bin/bash
# Records the demo tour and writes docs/screenshot.webp plus its still, docs/screenshot.png.
# Needs img2webp (brew install webp). The panel appears on screen for about 12 seconds.
set -euo pipefail

command -v img2webp >/dev/null || { echo "img2webp not found: brew install webp" >&2; exit 1; }

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/wifi-picker-animation.XXXXXX")"
trap 'rm -rf "$work"' EXIT

cd "$root"
swift build
mkdir "$work/raw" "$work/frames"
"$(swift build --show-bin-path)/WifiPicker" --record-tour "$work/raw"

swiftc -O scripts/make-screenshot.swift -o "$work/compose"
"$work/compose" tour "$work/raw" "$work/frames" >/dev/null
"$work/compose" still "$work/raw" "$work/screenshot.png" >/dev/null

hold_ms=2500
last=""
last_ms=0
encode=(-loop 0 -lossy -q 82 -m 6)
for frame in "$work"/frames/*.png; do
    ms=$(( 10#$(basename "$frame" .png) ))
    if [ -n "$last" ]; then encode+=(-d $(( ms - last_ms )) "$last"); fi
    last="$frame"
    last_ms="$ms"
done
encode+=(-d "$hold_ms" "$last")
img2webp "${encode[@]}" -o "$work/screenshot.webp"
mv "$work/screenshot.webp" "$work/screenshot.png" docs/
echo "wrote docs/screenshot.webp ($(ls "$work/frames" | wc -l | tr -d ' ') frames)"
