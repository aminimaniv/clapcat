#!/bin/bash
# Installs ClapCat for the current user on Linux (X11). No root needed; safe to run again.
#   ~/.local/share/clapcat   Python venv, onnxruntime, background-removal models
#   ~/.local/bin/clapcat     the command (runs the code in this folder)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}/clapcat"
FONTS="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/clapcat"

for c in python3 node npm curl ffmpeg pw-play; do
  command -v "$c" >/dev/null || { echo "missing: $c" >&2; exit 1; }
done
python3 -c 'import gi, cairo, PIL; gi.require_version("Gtk", "3.0")' ||
  { echo "missing: python3-gobject, python3-cairo, python3-pillow or gtk3" >&2; exit 1; }

mkdir -p "$DATA/memes" "$FONTS" "$HOME/.local/bin"
"$HERE/../fetch-memes.sh"
"$HERE/fetch-sounds.sh" || echo "  skipped the extra dog sound; the normal claps still work" >&2

echo "→ python packages"
[ -x "$DATA/venv/bin/python" ] || python3 -m venv --system-site-packages "$DATA/venv"
"$DATA/venv/bin/pip" install -q --disable-pip-version-check numpy

echo "→ background-removal runtime and models (about 400 MB, first time only)"
[ -d "$DATA/node_modules/onnxruntime-node" ] ||
  ONNXRUNTIME_NODE_INSTALL_CUDA=skip npm install --silent --no-audit --no-fund --prefix "$DATA" onnxruntime-node@1.31.1
fetch_model() {   # file name, name on rembg's release page, md5 published by rembg
  local f="$DATA/$1"
  [ -f "$f" ] && return
  curl -fL# -C - -o "$f.part" "https://github.com/danielgatis/rembg/releases/download/v0.0.0/$2"
  echo "$3  $f.part" | md5sum -c --status ||
    { rm -f "$f.part"; echo "$1: download is corrupt, run this again" >&2; exit 1; }
  mv "$f.part" "$f"
}
fetch_model isnet-general-use.onnx isnet-general-use.onnx fc16ebd8b0c10d971d3513d564d01e29
fetch_model birefnet-general-lite.onnx BiRefNet-general-bb_swin_v1_tiny-epoch_232.onnx 4fab47adc4ff364be1713e97b7e66334

if [ ! -f "$FONTS/Anton-Regular.ttf" ]; then
  echo "→ caption font (Anton, a free Impact lookalike)"
  curl -fsSL -o "$FONTS/Anton-Regular.ttf" https://raw.githubusercontent.com/google/fonts/main/ofl/anton/Anton-Regular.ttf
  fc-cache -f "$FONTS"
fi

cat > "$HOME/.local/bin/clapcat" <<SH
#!/bin/sh
exec "$DATA/venv/bin/python" "$HERE/clapcat.py" "\$@"
SH
chmod +x "$HOME/.local/bin/clapcat"

echo "→ cutting the memes out of their backgrounds (about 15 minutes, first time only)"
"$HOME/.local/bin/clapcat" --prepare
echo "✓ installed: try clapcat --cat"
