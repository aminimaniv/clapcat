"""ClapCat for Linux (X11): a meme cat or dog pops up and claps for you, sarcastically.
Linux counterpart of Sources/ClapCat.swift; uses GTK 3, cairo and PipeWire."""

import argparse
import bisect
import json
import math
import os
import random
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import prep

ROASTS = [
    "wow. it compiled.",
    "works on my machine",
    "0 errors. 847 warnings. ship it.",
    "you fixed the bug you wrote yesterday",
    "git push --force on a friday. legend.",
    "it's not a bug, it's a feature",
    "LGTM (didn't read it)",
    "only took 47 builds",
    "senior stack overflow engineer",
    "deployed to prod. no tests. hero.",
    "وای! کامپایل شد",
    "فقط ۴۷ بار بیلد گرفتی",
    "رو سیستم من که کار می‌کنه",
    "باگی که دیروز خودت ساختی رو فیکس کردی",
    "تست؟ تست مال ضعیفاست",
    "جمعه عصر دیپلوی کردی؟ دمت گرم",
    "console.log تا بی‌نهایت",
]
W, H = 600, 580
MAX_W, MAX_H = 540, 400
SHADES = [
    "########################",
    ".#WW#######..#WW#######.",
    "..#WW#####....#WW#####..",
    "...######......######...",
]
SOUNDS = prep.DATA / "sounds"
MEME_DIRS = [prep.HERE.parent / "memes", prep.HERE / "memes", prep.DATA / "memes"]


# --- Helpers

def clamp01(x):
    return min(1.0, max(0.0, x))


def ease_out_back(x):
    return 1 + 2.70158 * (x - 1) ** 3 + 1.70158 * (x - 1) ** 2


def ease_in_back(x):
    return 2.70158 * x ** 3 - 1.70158 * x * x


def ease_out_bounce(x):
    n, d = 7.5625, 2.75
    if x < 1 / d:
        return n * x * x
    if x < 2 / d:
        return n * (x - 1.5 / d) ** 2 + 0.75
    if x < 2.5 / d:
        return n * (x - 2.25 / d) ** 2 + 0.9375
    return n * (x - 2.625 / d) ** 2 + 0.984375


# --- Meme library

def all_memes():
    return sorted((f for d in MEME_DIRS if d.is_dir() for f in d.iterdir()
                   if f.suffix.lower() in prep.IMAGES | prep.VIDEOS), key=lambda f: f.name)


def kind(path):
    return path.stem.lower().split("-")[0]


def config(path):
    try:
        return json.loads(path.with_suffix(".json").read_text())
    except FileNotFoundError:
        return {}


def pick(wanted):
    """Alternates between animals, and avoids playing the same clip twice in a row."""
    state_file = prep.CACHE / "last.json"
    try:
        last = json.loads(state_file.read_text())
    except (OSError, ValueError):
        last = {}
    memes = all_memes()
    if wanted:
        memes = [m for m in memes if m.name.lower().startswith(wanted.lower())]
    else:
        memes = [m for m in memes if kind(m) != last.get("kind")] or memes
    # Clips that are already cut out come first: the others take minutes.
    memes = [m for m in memes if prep.is_ready(m, config(m))] or memes
    # Remembered per animal, so the cat and dog shortcuts each vary their clips.
    seen = last.get("files", {})
    pool = [m for m in memes if m.name != seen.get(kind(m))] or memes
    if not pool:
        return None
    choice = random.choice(pool)
    seen[kind(choice)] = choice.name
    prep.CACHE.mkdir(parents=True, exist_ok=True)
    state_file.write_text(json.dumps({"kind": kind(choice), "files": seen}))
    return choice


# --- The show: what plays when

def detect_claps(widths, delays, looping):
    """The silhouette is narrowest across the arms when the paws meet."""
    n = len(widths)
    if n <= 4:
        return []

    def at(i):
        return i % n if looping else (i if 0 <= i < n else None)

    def near(i, j):
        k = at(j)
        return widths[i if k is None else k]

    s = [(near(i, i - 1) + 2 * widths[i] + near(i, i + 1)) / 4 for i in range(n)]
    lo, hi = min(s), max(s)
    if hi - lo <= 1:
        return []
    out, start = [], 0.0
    for i in range(n):
        p, q = at(i - 1), at(i + 1)
        if p is not None and q is not None and s[i] <= s[p] and s[i] < s[q]:
            around = max(s[k] for k in map(at, range(i - 4, i + 5)) if k is not None)
            t = start + delays[i] / 2
            if around - s[i] > (hi - lo) * 0.25 and (not out or t - out[-1] > 0.22):
                out.append(t)
        start += delays[i]
    if looping and len(out) > 1 and out[0] + start - out[-1] < 0.22:
        out.pop()
    return out


class Show:
    def __init__(self, folder, cfg, loops, shades):
        self.meta = meta = json.loads((folder / "meta.json").read_text())
        self.folder = folder
        self.shades = shades
        self.freeze = meta["freeze"]
        self.eyes = meta["eyes"]
        segment = meta["sequence"]
        delays = [meta["delays"][str(i)] for i in segment]
        length = sum(delays)
        self.still = len(segment) == 1
        if self.still:
            self.sequence, self.starts, self.freeze_at = segment, [0.0], 3.4
            self.claps = [0.5 + i * 0.6 for i in range(5)]
        else:
            count = loops or cfg.get("loops") or (max(1, round(3.2 / length)) if length < 2 else 1)
            self.sequence, self.starts, t = [], [], 0.0
            for _ in range(count):
                for i, d in zip(segment, delays):
                    self.sequence.append(i)
                    self.starts.append(t)
                    t += d
            self.freeze_at = t
            if "clapFrames" in cfg:
                self.claps = [s for i, s in zip(self.sequence, self.starts) if i in cfg["clapFrames"]]
            else:
                found = detect_claps([meta["widths"][str(i)] for i in segment], delays, count > 1)
                self.claps = [c + k * length for k in range(count) for c in found]
                if not self.claps:   # nothing looks like a clap: keep a steady beat
                    self.claps = [0.4 + 0.55 * k for k in range(max(1, int((t - 0.6) / 0.55) + 1))]
        self.shades_at = self.freeze_at + 0.4
        self.exit_at = self.freeze_at + (1.9 if shades else 0.9)
        self.total = self.exit_at + 0.55

    def frame(self, t):
        if t >= self.freeze_at:
            return self.freeze
        return self.sequence[max(0, bisect.bisect_right(self.starts, t) - 1)]


# --- Drawing

class Scene:
    def __init__(self, show, message, subtitles=False):
        import cairo
        import gi
        gi.require_version("Pango", "1.0")
        gi.require_version("PangoCairo", "1.0")
        from gi.repository import Pango, PangoCairo
        from PIL import Image, ImageFilter
        self.cairo, self.Pango, self.PangoCairo = cairo, Pango, PangoCairo
        self.show = show
        self.subtitles = subtitles
        self.w, self.h = show.meta["width"], show.meta["height"]
        self.scale = min(MAX_W / self.w, MAX_H / self.h)

        # Each frame with its drop shadow baked in.
        self.pad = pad = 24
        blur, drop = 4 / self.scale, round(4 / self.scale)
        self.images = {}
        for i in set(show.sequence) | {show.freeze}:
            sticker = Image.open(show.folder / f"{i:03d}.png").convert("RGBA")
            size = (self.w + 2 * pad, self.h + 2 * pad)
            alpha = Image.new("L", size)
            alpha.paste(sticker.getchannel("A").point(lambda a: a * 0.45), (pad, pad + drop))
            full = Image.new("RGBA", size, "black")
            full.putalpha(alpha.filter(ImageFilter.GaussianBlur(blur)))
            full.alpha_composite(sticker, (pad, pad))
            data = bytearray(full.convert("RGBa").tobytes("raw", "BGRa"))   # cairo's layout
            self.images[i] = cairo.ImageSurface.create_for_data(
                data, cairo.FORMAT_ARGB32, *size, size[0] * 4)

        self.scratch = cairo.Context(cairo.ImageSurface(cairo.FORMAT_ARGB32, 1, 1))
        self.caption = self.layout_caption(message.upper())
        self.caption_y = self.place_caption()

    def text(self, c, s, font, px):
        layout = self.PangoCairo.create_layout(c)
        desc = self.Pango.FontDescription.from_string(font)
        desc.set_absolute_size(px * self.Pango.SCALE)
        layout.set_font_description(desc)
        layout.set_text(s, -1)
        return layout

    def place_caption(self):
        """Near the top, or for a short animal just above its head, clear of the final zoom."""
        lines, px = self.caption
        height = self.h * self.scale
        if not lines or height > MAX_H * 0.9:
            return 14
        face = sum(y for _, y in self.show.eyes) / 2 if self.show.eyes else self.h * 0.25
        head = H - height - 4 - 0.2 * face * self.scale
        text = sum(min(self.text(self.scratch, l, self.CAPTION_FONT, px).get_pixel_size()[1], px * 1.3) for l in lines)
        return max(14, head - text - 10)

    def layout_caption(self, s):
        """(lines, size): one line if it fits, otherwise split over two."""
        def width(line, px):
            return self.text(self.scratch, line, self.CAPTION_FONT, px).get_pixel_size()[0]

        room = W - 40
        if not s:
            return [], 0
        for px in range(42, 29, -2):
            if width(s, px) <= room:
                return [s], px
        words = s.split()
        splits = [[" ".join(words[:i]), " ".join(words[i:])] for i in range(1, len(words))]
        lines = min(splits, key=lambda ls: max(width(l, 40) for l in ls)) if splits else [s]
        for px in range(40, 13, -2):
            if all(width(l, px) <= room for l in lines):
                break
        return lines, px

    CAPTION_FONT = "Impact, Anton, Vazirmatn, Sans Bold"

    def draw(self, c, t):
        show, w, h, s = self.show, self.w, self.h, self.scale
        sw, sh = w * s, h * s
        enter = ease_out_back(clamp01(t / 0.45))
        leave = ease_in_back(clamp01((t - show.exit_at) / 0.45))
        dx, dy = 0.0, (1 - enter) * (sh + 40) + leave * (sh + 120)

        since = t - show.freeze_at
        if 0 <= since < 0.3:
            rng, amp = random.Random(int(t * 50)), 9 * (1 - since / 0.3)
            dx += (rng.random() - 0.5) * amp
            dy += (rng.random() - 0.5) * amp
        zoom = 1 + 0.2 * (1 - (1 - clamp01(since / 0.16)) ** 3)
        if show.eyes:
            (lx, ly), (rx, ry) = show.eyes
            face = (lx + rx) / 2, (ly + ry) / 2
        else:
            face = w / 2, h * 0.25
        squash = 0.0
        if show.still:
            past = [k for k in show.claps if t >= k]
            if past:
                squash = 0.14 * math.exp(-(t - past[-1]) * 11)

        c.save()
        c.translate((W - sw) / 2 + dx, H - sh - 4 + dy)
        c.scale(s, s)
        c.translate(w / 2, h)
        c.scale(1 + squash, 1 - squash * 0.7)
        c.translate(-w / 2, -h)
        c.translate(*face)
        c.scale(zoom, zoom)
        c.translate(-face[0], -face[1])
        c.set_source_surface(self.images[show.frame(t)], -self.pad, -self.pad)
        c.paint()
        if show.shades and show.eyes and t >= show.shades_at:
            self.draw_shades(c, ease_out_bounce(clamp01((t - show.shades_at) / 0.45)), face)
        c.restore()
        self.draw_caption(c, t)
        if self.subtitles:
            self.draw_subtitles(c, t)

    def draw_shades(self, c, progress, face):
        (lx, ly), (rx, ry) = self.show.eyes
        px = math.hypot(rx - lx, ry - ly) / 12   # the lenses' centres are 12 pixels apart
        c.save()
        c.translate(face[0], face[1] - (1 - progress) * (face[1] + 600))
        c.rotate(math.atan2(ry - ly, rx - lx))
        for r, row in enumerate(SHADES):
            for col, ch in enumerate(row):
                if ch != ".":
                    c.set_source_rgb(*((1, 1, 1) if ch == "W" else (0.03, 0.03, 0.03)))
                    c.rectangle((col - 12) * px, (r - 1.6) * px, px * 1.04, px * 1.04)
                    c.fill()
        c.restore()

    def draw_caption(self, c, t):
        lines, px = self.caption
        on = clamp01((t - 0.3) / 0.1) * (1 - clamp01((t - self.show.exit_at) / 0.25))
        if not lines or on <= 0:
            return
        c.push_group()
        c.set_line_join(self.cairo.LINE_JOIN_ROUND)
        c.set_line_width(6)
        y = self.caption_y
        for line in lines:
            layout = self.text(c, line, self.CAPTION_FONT, px)
            tw, th = layout.get_pixel_size()
            c.move_to((W - tw) / 2, y)
            self.PangoCairo.layout_path(c, layout)
            c.set_source_rgb(0, 0, 0)
            c.stroke_preserve()
            c.set_source_rgb(1, 1, 1)
            c.fill()
            y += min(th, px * 1.3)
        c.pop_group_to_source()
        c.paint_with_alpha(on)

    def draw_subtitles(self, c, t):
        show = self.show
        if 0.4 <= t < show.freeze_at:
            s = "[sarcastic clapping]"
        elif show.freeze_at <= t < show.exit_at:
            s = "[deal with it]" if show.shades and t >= show.shades_at else "[dramatic zoom]"
        else:
            return
        layout = self.text(c, s, "Monospace Semi-Bold", 16)
        tw, th = layout.get_pixel_size()
        x, y, bw, bh, r = (W - tw) / 2 - 10, H - 38 - th / 2, tw + 20, th + 8, 4
        c.new_sub_path()
        for cx, cy, a in ((x + bw - r, y + r, -90), (x + bw - r, y + bh - r, 0),
                          (x + r, y + bh - r, 90), (x + r, y + r, 180)):
            c.arc(cx, cy, r, math.radians(a), math.radians(a + 90))
        c.close_path()
        c.set_source_rgba(0, 0, 0, 0.8)
        c.fill()
        c.set_source_rgb(1, 1, 1)
        c.move_to(x + 10, y + 4)
        self.PangoCairo.show_layout(c, layout)


# --- Window

def usable_area(x, y, monitor):
    """(centre x, bottom y) for the monitor the mouse is on, above the bar if i3 knows of one."""
    try:
        out = subprocess.run(["i3-msg", "-t", "get_workspaces"], capture_output=True, timeout=1).stdout
        for ws in json.loads(out):
            r = ws["rect"]
            if (ws["visible"] and r["x"] <= x < r["x"] + r["width"]
                    and monitor.y <= r["y"] < monitor.y + monitor.height):
                return r["x"] + r["width"] // 2, r["y"] + r["height"]
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    return monitor.x + monitor.width // 2, monitor.y + monitor.height


def play(show, scene, wav):
    import cairo
    import gi
    gi.require_version("Gtk", "3.0")
    gi.require_version("Gdk", "3.0")
    from gi.repository import Gdk, GLib, Gtk

    ok, _ = Gtk.init_check([])
    if not ok:
        sys.exit("clapcat: no display")
    display = Gdk.Display.get_default()
    _, mx, my = display.get_default_seat().get_pointer().get_position()
    area = display.get_monitor_at_point(mx, my).get_geometry()

    # A popup is not managed by i3: it floats over everything, on every workspace, unfocused.
    win = Gtk.Window(type=Gtk.WindowType.POPUP)
    win.set_app_paintable(True)
    visual = win.get_screen().get_rgba_visual()
    if visual:
        win.set_visual(visual)
    win.set_accept_focus(False)
    win.set_default_size(W, H)
    mid, bottom = usable_area(mx, my, area)
    win.move(mid - W // 2, bottom - H)
    # The window only ever repaints from here, so the clock starts with the first frame.
    clock = {"start": None}
    sound = []

    def draw(_, c):
        if clock["start"] is None:
            clock["start"] = time.monotonic()
            if wav:
                sound.append(subprocess.Popen(["pw-play", str(wav)], stdin=subprocess.DEVNULL))
        c.set_operator(cairo.OPERATOR_SOURCE)
        c.set_source_rgba(0, 0, 0, 0)
        c.paint()
        c.set_operator(cairo.OPERATOR_OVER)
        scene.draw(c, time.monotonic() - clock["start"])
        return True

    def tick(*_):
        if clock["start"] and time.monotonic() - clock["start"] >= show.total:
            win.hide()
            Gtk.main_quit()
            return GLib.SOURCE_REMOVE
        win.queue_draw()
        return GLib.SOURCE_CONTINUE

    win.connect("draw", draw)
    win.realize()
    win.input_shape_combine_region(cairo.Region())   # clicks go straight through
    win.show()
    win.add_tick_callback(tick)
    Gtk.main()
    for p in sound:
        p.wait()   # let the echo ring out


# --- Command line

def notify(text):
    """Said on screen too, because a keyboard shortcut has no terminal."""
    print(f"clapcat: {text}", file=sys.stderr)
    try:
        subprocess.run(["notify-send", "-a", "ClapCat", "ClapCat", text], timeout=2, stderr=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired):
        pass


def main():
    ap = argparse.ArgumentParser(
        prog="clapcat", description="a meme cat or dog pops up and claps for you, sarcastically 👏",
        epilog=f"Add your own: drop GIF / WebP / MP4 files named cat-… or dog-… in {MEME_DIRS[-1]}")
    ap.add_argument("message", nargs="*", help="meme caption (default: the meme's own, or a random developer roast)")
    ap.add_argument("--cat", dest="meme", action="store_const", const="cat", help="cat only")
    ap.add_argument("--dog", dest="meme", action="store_const", const="dog", help="dog only")
    ap.add_argument("--meme", metavar="NAME", help="a specific meme, by file name")
    ap.add_argument("--loops", type=int, metavar="N", help="how many times to play the clip")
    ap.add_argument("-m", "--mute", action="store_true", help="no sound")
    ap.add_argument("--sound", metavar="NAME", help="play this sound this time (see --list-sounds)")
    ap.add_argument("--set-sound", metavar="NAME", help="make this the animal's usual sound")
    ap.add_argument("--list-sounds", action="store_true", help=f"list the sounds in {SOUNDS}/<animal>")
    ap.add_argument("--no-text", action="store_true", help="no caption")
    ap.add_argument("--subtitles", action="store_true", help="show [sarcastic clapping] and so on at the bottom")
    ap.add_argument("--no-shades", action="store_true", help="skip the deal-with-it ending")
    ap.add_argument("--list", action="store_true", help="list the memes it knows about")
    ap.add_argument("--prepare", action="store_true", help="cut out every meme now")
    ap.add_argument("--snapshot", metavar="BASE", help=argparse.SUPPRESS)
    ap.add_argument("--at", default="0.2,1.0,3.3,3.6,4.4", help=argparse.SUPPRESS)
    # Your own animals get an option too: pitbull-1.webp adds --pitbull.
    for name in sorted({kind(m) for m in all_memes()} - {"cat", "dog"}):
        if name.isidentifier() and f"--{name}" not in ap._option_string_actions:
            ap.add_argument(f"--{name}", dest="meme", action="store_const", const=name, help=f"{name} only")
    args = ap.parse_args()

    animal = (args.meme or "dog").lower().split("-")[0]
    if args.list_sounds or args.sound or args.set_sound:
        import sound
        names = [*sound.choices(SOUNDS, animal), sound.RANDOM]
        if args.list_sounds:
            usual = sound.selected(SOUNDS, animal)
            print(*(n + (" (usual)" if n == usual else "") for n in names), sep="\n")
            return
        for name in filter(None, (args.sound, args.set_sound)):
            if name not in names:
                sys.exit(f"clapcat: no {animal} sound called {name!r}; there is: {', '.join(names)}")
        if args.set_sound:
            sound.select(SOUNDS, animal, args.set_sound)
            print(f"clapcat: the {animal} now uses {args.set_sound}")
            return
        args.meme = args.meme or animal

    if args.list:
        print(*all_memes(), sep="\n")
        return
    if args.prepare:
        try:
            for m in all_memes():
                prep.prepare(m, config(m))
        except prep.Busy:
            sys.exit("clapcat: already preparing memes in another run")
        return

    meme = pick(args.meme)
    if not meme:
        sys.exit(f"clapcat: no meme matches; put a GIF in {MEME_DIRS[-1]}")
    cfg = config(meme)
    if not prep.is_ready(meme, cfg):
        notify(f"Cutting out {meme.stem} for the first time. This can take several minutes.")
    try:
        folder = prep.prepare(meme, cfg)
    except prep.Busy:
        notify("Still cutting out the memes. Try again in a few minutes.")
        return
    loops = args.loops and min(20, max(1, args.loops))
    show = Show(folder, cfg, loops, not args.no_shades)
    message = "" if args.no_text else " ".join(args.message) or cfg.get("caption") or random.choice(ROASTS)

    if args.snapshot:
        import cairo
        import sound
        scene = Scene(show, message, args.subtitles)
        for t in map(float, args.at.split(",")):
            surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, W, H)
            c = cairo.Context(surface)
            c.set_source_rgb(0.20, 0.24, 0.32)
            c.paint()
            scene.draw(c, t)
            surface.write_to_png(f"{args.snapshot}-{meme.stem}-{t:.2f}.png")
        sound.write_wav(f"{args.snapshot}-{meme.stem}.wav", show, sound.find_custom(SOUNDS, kind(meme), args.sound))
        print(meme.stem, "claps at", [round(x, 2) for x in show.claps],
              "freeze at", round(show.freeze_at, 2), "total", round(show.total, 2))
        return

    # Give the terminal back right away, like `open` does on the Mac.
    if os.fork():
        return
    os.setsid()
    with tempfile.TemporaryDirectory(prefix="clapcat-") as tmp:
        wav = None
        if not args.mute:
            import sound
            wav = Path(tmp) / "show.wav"
            sound.write_wav(wav, show, sound.find_custom(SOUNDS, kind(meme), args.sound))
        play(show, Scene(show, message, args.subtitles), wav)


if __name__ == "__main__":
    main()
