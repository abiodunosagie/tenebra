#!/bin/zsh
# Put every Fluted Glass still in a visible folder, so macOS Screen Saver (a photo slideshow with
# Source: a folder) can show them. Hard links: no extra disk space, and Tenebra's library is untouched.
set -euo pipefail
lib="$HOME/Library/Application Support/Tenebra/Library"
out="${1:-$HOME/Pictures/Tenebra Fluted Glass}"
mkdir -p "$out"
n=0
for d in "$lib"/fluted-deep-*/; do
  [[ "$d" == *fluted-deep-motion-* ]] && continue
  [[ -f "$d/meta.json" && -f "$d/wallpaper.jpg" ]] || continue
  title=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["title"])' "$d/meta.json")
  title=${title//\//-}
  ln -f "$d/wallpaper.jpg" "$out/$title.jpg"
  n=$((n+1))
done
echo "$n stills in $out"
