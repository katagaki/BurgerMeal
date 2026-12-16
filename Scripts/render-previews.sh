#!/bin/zsh
# Render both versions from the same built app and camera settings.
set -euo pipefail
cd "$(dirname "$0")/.."
bin="Build/Meal Viewer.app/Contents/MacOS"
dest="${1:-Previews}"
mkdir -p "$dest/realtime"
work=$(mktemp -d "$dest/.render.XXXXXX")
trap 'rm -f "$work/frame.png" "$work/live.png" "$work/.frame.png.tmp"; rmdir "$work"' EXIT

render_view() {
    local name=$1
    shift
    local state
    "$bin/MealViewer" --snapshot "$work/live.png" "$@"
    state=$("$bin/MealViewer" --snapshot /dev/null --print-state "$@")
    [[ "$state" == --target* ]] || { echo "Invalid camera state for $name" >&2; exit 1; }
    "$bin/mealrender" --out "$work/frame.png" --width 1920 --height 1200 \
        --spp 320 --lens 0.0036 ${=state} | grep -E '^(ready|spp 320 )'
    sips -z 800 1280 "$work/frame.png" >/dev/null
    mv "$work/frame.png" "$dest/$name.png"
    mv "$work/live.png" "$dest/realtime/$name.png"
    echo "Finished $name"
}

render_view burger --focus Burger --zoom 0.5 --el 16 --az 20
render_view burger-exploded --focus Burger --explode 1
render_view fries --focus Fries --zoom 0.6 --el 14
render_view cola --focus Cola --zoom 0.84 --el 14
render_view diner
render_view studio --studio --zoom 0.85 --el 16
render_view wide --zoom 1.7 --el 28 --az 35
render_view exploded --explode 1
render_view studio-exploded --studio --explode 1
