#!/bin/bash
# Builds build/ClapCat.app: compiles, bundles the memes, cuts them out once, draws the icon.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/ClapCat.app
BIN="$APP/Contents/MacOS/ClapCat"
WORK=build/work

shopt -s nullglob
media=(memes/*.gif memes/*.webp memes/*.png memes/*.mp4 memes/*.mov memes/*.m4v)
if [ ${#media[@]} -eq 0 ]; then
  echo "memes/ has no GIFs yet: run ./fetch-memes.sh first (or put your own GIFs there)." >&2
  exit 1
fi

rm -rf "$APP" "$WORK"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/memes" "$WORK/AppIcon.iconset"

echo "→ compiling"
xcrun swiftc -O -parse-as-library -target "$(uname -m)-apple-macos14.0" Sources/*.swift -o "$BIN"
cp Info.plist "$APP/Contents/Info.plist"
cp memes/* "$APP/Contents/Resources/memes/"

echo "→ cutting the memes out of their backgrounds (cached after the first time)"
"$BIN" --prepare

echo "→ drawing the icon"
"$BIN" --icon "$WORK/icon_1024.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$WORK/icon_1024.png" --out "$WORK/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$WORK/icon_1024.png" --out "$WORK/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP" >/dev/null 2>&1 || true
rm -rf "$WORK"
echo "✓ built $APP"
