#!/bin/bash
# Downloads the "afarin" meme sound from Aparat and bleeps its last word.
# It belongs to its creator, so like the GIFs it is not in the repo.
#   clapcat --dog --sound afarin            with a small beep
#   clapcat --dog --sound afarin-silence    with silence instead
set -euo pipefail
OUT="${XDG_DATA_HOME:-$HOME/.local/share}/clapcat/sounds/dog"
mkdir -p "$OUT"
if [ -f "$OUT/afarin.wav" ] && [ -f "$OUT/afarin-silence.wav" ]; then
  echo "✓ afarin (already here)"
  exit 0
fi

echo "→ afarin"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
curl -sSfL -o "$TMP/info.json" https://www.aparat.com/api/fa/v1/video/video/show/videohash/ovs28yt
URL="$(python3 -c '
import json, re, sys
links = re.findall(r"https?://[^\"\\ ]+\.mp4[^\"\\ ]*", json.dumps(json.load(open(sys.argv[1]))))
print(links[-1] if links else "")' "$TMP/info.json")"
[ -n "$URL" ] || { echo "afarin: no download link found" >&2; exit 1; }
curl -sSfL -o "$TMP/clip.mp4" "$URL"

# Cut before the last word (2.92 s), then add a short beep, or nothing.
CUT="aresample=44100,aformat=channel_layouts=stereo,atrim=0.09:2.92,asetpts=PTS-STARTPTS,afade=t=out:st=2.81:d=0.02,apad=pad_dur=0.5"
ffmpeg -v error -y -i "$TMP/clip.mp4" -vn -af "$CUT" "$TMP/silence.wav" </dev/null
ffmpeg -v error -y -i "$TMP/silence.wav" -f lavfi -i "sine=f=1000:r=44100:d=0.22" -filter_complex \
  "[1]volume=0.8,aformat=channel_layouts=stereo,afade=t=in:d=0.01,afade=t=out:st=0.2:d=0.02,adelay=2870:all=1[b];[0][b]amix=inputs=2:duration=first:normalize=0" \
  "$TMP/beep.wav" </dev/null
mv "$TMP/beep.wav" "$OUT/afarin.wav"
mv "$TMP/silence.wav" "$OUT/afarin-silence.wav"
# The first clap in the sound, to line it up with the paws.
echo '{ "clap": 0.41 }' | tee "$OUT/afarin.json" > "$OUT/afarin-silence.json"
