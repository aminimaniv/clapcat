#!/bin/bash
# Downloads the meme GIFs from Giphy into memes/.
# They belong to their creators (exSHOHRUH, MRPERAK, hakimdoski10), so they are not in the repo.
set -euo pipefail
cd "$(dirname "$0")/memes"

while read -r name id; do
  if [ -f "$name.gif" ]; then
    echo "✓ $name.gif (already here)"
    continue
  fi
  echo "→ $name.gif"
  curl -sSfL -o "$name.gif.part" "https://i.giphy.com/$id.gif"
  mv "$name.gif.part" "$name.gif"
done <<'EOF'
cat-1 8oRH6NS8anmyoNf0qi
cat-2 774uK11mxE3W0cjE8L
dog-1 My5zUp7tAwTIcStgtJ
dog-2 eyuFosy9AC5RDEzyQL
EOF
