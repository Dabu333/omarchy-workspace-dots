#!/bin/bash
# Render preview.png (1600x900, the still picture), preview.gif (the marketplace
# card: it takes priority over preview.png and plays on hover) and
# assets/readme/card.gif, both GIFs 960x540, 150 frames at 12.5 fps = one 12 s
# loop, from assets/preview/preview.html. The marketplace refuses an animated
# preview over 120 megapixels in all frames (preview-invalid) and shows it at
# most 960 wide: 960x540x150 = 77.8 megapixels.
# Needs chromium, ffmpeg and the fonts "JetBrainsMono Nerd Font" and "Noto Sans".
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); repo=$(cd "$here/../.." && pwd)
frames=$(mktemp -d); trap 'rm -rf "$frames"' EXIT

shot() { # shot <output.png> <query string>
  chromium --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
    --window-size=1600,900 --screenshot="$1" "file://$here/preview.html$2" >/dev/null 2>&1
  [ -s "$1" ] || { echo "render failed: $1" >&2; exit 1; }
}

shot "$repo/preview.png" ""
for n in $(seq 0 149); do
  shot "$frames/$(printf %03d "$n").png" "?t=$((n * 80))" &
  (( (n + 1) % 8 )) || wait
done; wait
gif() { # gif <output.gif> <width:height>
  ffmpeg -loglevel error -y -framerate 12.5 -i "$frames/%03d.png" -filter_complex \
    "scale=$2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=full[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
    "$1"
}
gif "$repo/assets/readme/card.gif" 960:540
cp "$repo/assets/readme/card.gif" "$repo/preview.gif"
px=$(ffprobe -v error -count_frames -select_streams v:0 -of csv=p=0 \
  -show_entries stream=width,height,nb_read_frames "$repo/preview.gif" | awk -F, '{print $1 * $2 * $3}')
(( px > 0 && px <= 120000000 )) || { echo "preview.gif: $px pixels in all frames, marketplace limit 120000000" >&2; exit 1; }
ls -l "$repo/preview.png" "$repo/preview.gif" "$repo/assets/readme/card.gif"
