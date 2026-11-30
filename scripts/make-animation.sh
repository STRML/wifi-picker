#!/bin/bash
# Records the demo tour and writes docs/screenshot.webp.
# Needs img2webp (brew install webp). The panel appears on screen for about 12 seconds.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/wifi-picker-animation.XXXXXX")"
trap 'rm -rf "$work"' EXIT

cd "$root"
swift build
mkdir "$work/raw" "$work/frames"
"$(swift build --show-bin-path)/WifiPicker" --record-tour "$work/raw"

pairs=(closed "$work/frames/closed.png")
for raw in "$work"/raw/*.png; do
    pairs+=("$raw" "$work/frames/$(basename "$raw")")
done
swiftc -O scripts/make-screenshot.swift -o "$work/compose"
"$work/compose" "${pairs[@]}" >/dev/null

hold_ms=2500
last=""
last_ms=0
encode=(-loop 0 -lossy -q 82 -m 6 -d 900 "$work/frames/closed.png")
for frame in "$work"/frames/[0-9]*.png; do
    ms=$(( 10#$(basename "$frame" .png) ))
    if [ -n "$last" ]; then encode+=(-d $(( ms - last_ms )) "$last"); fi
    last="$frame"
    last_ms="$ms"
done
encode+=(-d "$hold_ms" "$last")
img2webp "${encode[@]}" -o docs/screenshot.webp
echo "wrote docs/screenshot.webp ($(ls "$work/raw" | wc -l | tr -d ' ') frames)"
