#!/bin/bash
# Render assets/readme/demo.gif (1280x720, 672 frames at 20 fps = one 33.6 s loop)
# from assets/demo/demo.html, a simulated screen recording of the bar.
# Needs chromium, ffmpeg and the fonts "JetBrainsMono Nerd Font" and "Noto Sans".
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); repo=$(cd "$here/../.." && pwd)
frames=$(mktemp -d); trap 'rm -rf "$frames"' EXIT

for n in $(seq 0 671); do
  out="$frames/$(printf %03d "$n").png"
  chromium --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
    --window-size=1600,900 --screenshot="$out" "file://$here/demo.html?t=$((n * 50))" >/dev/null 2>&1 &
  (( (n + 1) % 8 )) || wait
done; wait
for f in "$frames"/*.png; do [ -s "$f" ] || { echo "render failed: $f" >&2; exit 1; }; done
[ "$(ls "$frames" | wc -l)" -eq 672 ] || { echo "render failed: frame count" >&2; exit 1; }
ffmpeg -loglevel error -y -framerate 20 -i "$frames/%03d.png" -filter_complex \
  "scale=1280:720:flags=lanczos,split[a][b];[a]palettegen=stats_mode=full[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" \
  "$repo/assets/readme/demo.gif"
ls -l "$repo/assets/readme/demo.gif"
