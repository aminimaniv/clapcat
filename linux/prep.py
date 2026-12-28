"""Turns a meme (GIF, WebP, PNG, video) into cached "sticker" frames: the animal cut out of its
background, with a white border. Linux counterpart of Sources/Prep.swift."""

import fcntl
import hashlib
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter, ImageSequence

VERSION = 2
MODEL_SIZE = 1024
BORDER = 6
MODELS = {"isnet": "isnet-general-use.onnx",            # about 1 s per frame
          "birefnet": "birefnet-general-lite.onnx"}     # better, about 8 s per frame
IMAGES = {".gif", ".webp", ".png", ".apng", ".jpg", ".jpeg"}
VIDEOS = {".mp4", ".mov", ".m4v", ".webm"}

HERE = Path(__file__).resolve().parent
DATA = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share") / "clapcat"
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "clapcat"


def load_frames(path):
    """[(RGB image, delay in seconds, alpha channel or None)]"""
    if path.suffix.lower() in VIDEOS:
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run(["ffmpeg", "-v", "error", "-t", "8", "-i", str(path), "-vf",
                            "fps=15,scale='min(640,iw)':'min(640,ih)':force_original_aspect_ratio=decrease",
                            f"{tmp}/%04d.png"], check=True, stdin=subprocess.DEVNULL)
            return [(Image.open(f).convert("RGB"), 1 / 15, None) for f in sorted(Path(tmp).glob("*.png"))]
    out = []
    with Image.open(path) as im:
        for frame in ImageSequence.Iterator(im):
            delay = (frame.info.get("duration") or 100) / 1000
            rgba = frame.convert("RGBA")
            flat = Image.new("RGBA", rgba.size, "white")
            flat.alpha_composite(rgba)
            alpha = rgba.getchannel("A")
            out.append((flat.convert("RGB"), 0.1 if delay < 0.02 else delay,
                        alpha if alpha.getextrema()[0] < 128 else None))
    return out


def run_model(images, model, log):
    CACHE.mkdir(parents=True, exist_ok=True)
    n = MODEL_SIZE
    with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
        with open(f"{tmp}/in", "wb") as f:
            for im in images:
                a = np.asarray(im.resize((n, n), Image.Resampling.LANCZOS))
                f.write(a.transpose(2, 0, 1).tobytes())
        proc = subprocess.Popen(
            ["node", str(HERE / "cutout.mjs"), str(DATA / MODELS[model]),
             f"{tmp}/in", f"{tmp}/out", str(len(images))],
            env={**os.environ, "CLAPCAT_HOME": str(DATA)}, stdout=subprocess.PIPE, text=True)
        for line in proc.stdout:
            log(line.rstrip())
        if proc.wait() != 0:
            raise RuntimeError("background removal failed")
        raw = np.fromfile(f"{tmp}/out", np.uint8).reshape(len(images), n, n)
    return [Image.fromarray(m).resize(im.size, Image.Resampling.LANCZOS) for m, im in zip(raw, images)]


def cut(images, cfg, log):
    """Masks for the images. `crop` (keep only this) and `erase` (paint this out) are rectangles
    that help when the background confuses the model."""
    box = tuple(cfg.get("crop") or (0, 0, *images[0].size))
    if "erase" in cfg:
        images = [im.copy() for im in images]
        for im in images:
            im.paste((100, 95, 90), tuple(cfg["erase"]))
    out = []
    for im, part in zip(images, run_model([im.crop(box) for im in images], cfg.get("model", "isnet"), log)):
        mask = Image.new("L", im.size)
        # Half-transparent patches are the model being unsure: push them to one side or the other.
        mask.paste(part.point(lambda v: max(0, min(255, round((v - 60) * 255 / 80)))), box[:2])
        if "erase" in cfg:
            mask.paste(0, tuple(cfg["erase"]))
        out.append(keep_subject(mask))
    return out


def keep_subject(mask):
    """Drops everything not connected to the biggest blob (watermarks, stray background)."""
    small = mask.resize((mask.width // 4, mask.height // 4), Image.Resampling.BOX)   # plenty, and fast
    solid = np.asarray(small) > 60
    h, w = solid.shape
    labels = np.zeros((h, w), np.int32)
    best, best_size, label = 0, 0, 0
    for y0, x0 in np.argwhere(solid):
        if labels[y0, x0]:
            continue
        label += 1
        labels[y0, x0] = label
        stack, size = [(y0, x0)], 0
        while stack:
            y, x = stack.pop()
            size += 1
            for yy, xx in ((y - 1, x), (y + 1, x), (y, x - 1), (y, x + 1)):
                if 0 <= yy < h and 0 <= xx < w and solid[yy, xx] and not labels[yy, xx]:
                    labels[yy, xx] = label
                    stack.append((yy, xx))
        if size > best_size:
            best, best_size = label, size
    if not best:
        return mask
    keep = Image.fromarray(((labels == best) * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(3))
    keep = keep.resize(mask.size, Image.Resampling.BILINEAR)
    return Image.fromarray(np.minimum(np.asarray(mask), np.asarray(keep)))


def arm_width(px):
    """Mean silhouette width over the arms: narrow when the paws meet. Used to detect claps."""
    on = px > 100
    rows = np.flatnonzero(on.any(axis=1))
    if len(rows) < 10:
        return 0.0
    top, height = rows[0], rows[-1] - rows[0]
    widths = []
    for row in on[top + int(height * 0.28):top + int(height * 0.62)]:
        xs = np.flatnonzero(row)
        if len(xs):
            widths.append(xs[-1] - xs[0])
    return float(np.mean(widths)) if widths else 0.0


def guess_eyes(px):
    """No eye detector here, so guess from the silhouette: the head is the top of the body."""
    on = px > 100
    rows = np.flatnonzero(on.any(axis=1))
    if len(rows) < 10:
        return None
    top, height = rows[0], rows[-1] - rows[0]
    xs = np.flatnonzero(on[top + int(height * 0.12):top + int(height * 0.2)].any(axis=0))
    if not len(xs):
        return None
    mid, half, y = (xs[0] + xs[-1]) / 2, (xs[-1] - xs[0]) * 0.2, top + height * 0.17
    return [[mid - half, y], [mid + half, y]]


def process(path, cfg, out, log):
    raw = load_frames(path)
    n = len(raw)
    first = min(max(0, cfg.get("from", 0)), n - 1)
    last = min(max(first, cfg.get("to", n - 1)), n - 1)
    freeze = min(max(0, cfg.get("freeze", last)), n - 1)
    used = sorted({*range(first, last + 1), freeze})   # the rest never shows: don't cut it out
    images = [raw[i][0] for i in used]
    log(f"preparing {path.name}: {len(used)} frames")

    alphas = [raw[i][2] for i in used]
    # Transparent all along: somebody already cut it out.
    masks = alphas if all(alphas) else cut(images, cfg, log)
    arrays = [np.asarray(m) for m in masks]
    union = np.maximum.reduce(arrays) > 60
    W, H = images[0].size
    pad = BORDER + 3
    if union.any():
        ys, xs = np.flatnonzero(union.any(axis=1)), np.flatnonzero(union.any(axis=0))
        box = (max(0, int(xs[0]) - pad), max(0, int(ys[0]) - pad),
               min(W, int(xs[-1]) + pad + 1), min(H, int(ys[-1]) + pad + 1))
    else:
        log("  no subject found, using the frames uncut")
        masks = [Image.new("L", (W, H), 255)] * len(images)
        box = (0, 0, W, H)

    for i, im, mask in zip(used, images, masks):
        border = mask.filter(ImageFilter.MaxFilter(BORDER * 2 + 1)).filter(ImageFilter.GaussianBlur(1))
        sticker = Image.new("RGBA", im.size, "white")
        sticker.paste(im, mask=mask)
        sticker.putalpha(border)
        sticker.crop(box).save(out / f"{i:03d}.png", compress_level=1)

    eyes = cfg.get("eyes") or guess_eyes(arrays[used.index(freeze)])
    meta = {
        "sequence": list(range(first, last + 1)), "freeze": freeze,
        "delays": {i: raw[i][1] for i in used},
        "widths": {i: arm_width(a) for i, a in zip(used, arrays)},
        "width": box[2] - box[0], "height": box[3] - box[1],
        "eyes": eyes and [[x - box[0], y - box[1]] for x, y in eyes],
    }
    (out / "meta.json").write_text(json.dumps(meta))


def cache_dir(path, cfg):
    """Changes when the GIF or its settings change."""
    st = path.stat()
    key = json.dumps([VERSION, str(path), st.st_size, st.st_mtime_ns, cfg], sort_keys=True)
    return CACHE / f"{path.stem}-{hashlib.sha256(key.encode()).hexdigest()[:12]}"


def is_ready(path, cfg):
    return (cache_dir(path, cfg) / "meta.json").exists()


class Busy(Exception):
    pass


def prepare(path, cfg, log=print):
    """The cache folder for this meme, made on first use. Raises Busy if another run is cutting:
    the models need gigabytes of memory, so only one may run at a time."""
    out = cache_dir(path, cfg)
    if is_ready(path, cfg):
        return out
    CACHE.mkdir(parents=True, exist_ok=True)
    with open(CACHE / "lock", "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Busy from None
        tmp = Path(tempfile.mkdtemp(prefix="new-", dir=CACHE))
        try:
            process(path, cfg, tmp, log)
            shutil.rmtree(out, ignore_errors=True)
            tmp.rename(out)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)
    return out
