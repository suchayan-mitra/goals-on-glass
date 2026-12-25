#!/bin/bash
# Compose the built-in tracks again and store them where the TV app reads them.
# Needs Flutter and ffmpeg. Only after changing tool/make_music.dart.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
dart compile exe tool/make_music.dart -o "$work/make" >/dev/null
"$work/make" "$work"
mkdir -p android/app/src/main/res/raw
encode() {
  local track=$1 heard
  # Two passes give every track the same loudness without squeezing it.
  heard=$(ffmpeg -hide_banner -nostats -i "$work/$track.wav" \
    -af loudnorm=I=-21:TP=-2:LRA=11:print_format=json -f null - 2>&1 | sed -n '/^{/,/^}/p')
  value() { sed -n "s/.*\"$1\" : \"\([^\"]*\)\".*/\1/p" <<<"$heard"; }
  ffmpeg -hide_banner -loglevel error -y -i "$work/$track.wav" \
    -af "loudnorm=I=-21:TP=-2:LRA=11:linear=true:measured_I=$(value input_i):measured_TP=$(value input_tp):measured_LRA=$(value input_lra):measured_thresh=$(value input_thresh):offset=$(value target_offset)" \
    -ar 44100 -c:a aac -b:a 128k -map_metadata -1 -movflags +faststart \
    "android/app/src/main/res/raw/$track.m4a"
  echo "$track.m4a: $(($(stat -f %z "android/app/src/main/res/raw/$track.m4a" 2>/dev/null || stat -c %s "android/app/src/main/res/raw/$track.m4a") / 1024)) KB"
}
jobs=()
for track in first_light still_water evening_glow; do
  (encode "$track") &
  jobs+=($!)
done
for job in "${jobs[@]}"; do wait "$job"; done
