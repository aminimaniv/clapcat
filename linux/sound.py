"""The synthesised soundtrack: claps in an empty hall, a boom, an 8-bit sting.
Linux counterpart of ClapAudio in Sources/ClapCat.swift."""

import json
import math
import random
import subprocess
import wave

import numpy as np

SR = 44_100


def add(track, at, samples):
    i = int(at * SR)
    part = samples[:max(0, len(track) - i)]
    track[i:i + len(part)] += part


def clap(seed):
    """Three quick bursts of band-passed noise and a short tail."""
    rng = random.Random(seed)
    f0, q = 900 + 600 * rng.random(), 0.8
    w0 = 2 * math.pi * f0 / SR
    alpha = math.sin(w0) / (2 * q)
    a0 = 1 + alpha
    b0, a1, a2 = alpha / a0, -2 * math.cos(w0) / a0, (1 - alpha) / a0
    bursts = [0.0, 0.009 + 0.003 * rng.random(), 0.018 + 0.004 * rng.random()]
    tail, tau = bursts[2] + 0.004, 0.045 + 0.03 * rng.random()
    level = 0.85 + 0.3 * rng.random()

    t = np.arange(int(0.25 * SR)) / SR
    env = np.zeros_like(t)
    for b in bursts:
        env += np.where(t >= b, np.exp(-np.maximum(0, t - b) / 0.0028), 0)
    env += np.where(t >= tail, 0.7 * np.exp(-np.maximum(0, t - tail) / tau), 0)
    noise = np.random.default_rng(seed).uniform(-1, 1, len(t)) * env

    out, x1, x2, y1, y2 = [], 0.0, 0.0, 0.0, 0.0
    for x in noise.tolist():
        y = b0 * (x - x2) - a1 * y1 - a2 * y2
        x2, x1, y2, y1 = x1, x, y1, y
        out.append(y)
    return (np.array(out) * 2.4 + noise * 0.12) * level


def reverb(x, spread):
    """Schroeder reverb: damped combs into allpasses, computed one delay-length block at a time."""
    damp = 0.3
    fir = (1 - damp) * damp ** np.arange(12)   # the one-pole damping filter, truncated
    k = len(fir) - 1
    n = len(x)
    out = np.zeros(n)
    for d in (1116, 1188, 1277, 1356, 1422, 1491):
        d += spread
        buf = np.zeros(n + d + k)              # buf[i + d + k] is what the comb stores at time i
        for s in range(0, n, d):
            e = min(n, s + d)
            y = buf[s:e + k]
            buf[s + d + k:e + d + k] = x[s:e] + 0.84 * np.convolve(y, fir, "valid")
        out += buf[k:n + k] / 6
    for d in (556, 441, 341):
        d += spread
        buf = np.zeros(n + d)
        for s in range(0, n, d):
            e = min(n, s + d)
            buf[s + d:e + d] = out[s:e] + 0.5 * buf[s:e]
        out = buf[:n] - out
    return out


def boom():
    t = np.arange(int(1.1 * SR)) / SR
    phase = np.cumsum(2 * np.pi * (42 + 70 * np.exp(-t * 14)) / SR)
    body = np.tanh(3 * np.sin(phase)) * np.minimum(1, t / 0.003) * np.exp(-t / 0.32) * 1.1
    return body + np.random.default_rng(99).uniform(-1, 1, len(t)) * np.exp(-t / 0.012) * 0.5


def chiptune():
    parts = []
    for f, d in ((523.25, 0.08), (659.25, 0.08), (783.99, 0.08), (1046.5, 0.3)):
        t = np.arange(int(d * SR)) / SR
        env = np.minimum(1, t / 0.003) * np.minimum(1, (d - t) / 0.01)
        if d == 0.3:
            env *= np.exp(-t / 0.18)
        parts.append(np.where(np.sin(2 * np.pi * f * t) >= 0, 1, -1) * env * 0.1)
    return np.concatenate(parts)


CLAPS, RANDOM = "claps", "random"


def choices(folder, kind):
    """{name: file} for an animal: what is in sounds/dog/ and so on. None is the generated claps."""
    here = folder / kind
    files = sorted(here.iterdir()) if here.is_dir() else []
    return {CLAPS: None, **{f.stem: f for f in files if f.suffix.lower() in (".wav", ".mp3", ".ogg", ".m4a")}}


def selected(folder, kind):
    try:
        return json.loads((folder / "selected.json").read_text()).get(kind, CLAPS)
    except (OSError, ValueError):
        return CLAPS


def select(folder, kind, name):
    folder.mkdir(parents=True, exist_ok=True)
    try:
        state = json.loads((folder / "selected.json").read_text())
    except (OSError, ValueError):
        state = {}
    state[kind] = name
    (folder / "selected.json").write_text(json.dumps(state, ensure_ascii=False))


def find_custom(folder, kind, name=None):
    """The file to play for this animal, or None for the generated claps."""
    options = choices(folder, kind)
    name = name or selected(folder, kind)
    return random.choice(list(options.values())) if name == RANDOM else options.get(name)


def custom_tracks(path, show, n):
    """The custom sound, started so that its first clap falls on the animal's first clap.
    The moment of that clap, in seconds, comes from {"clap": …} in a JSON file next to it."""
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", str(path), "-f", "f32le", "-ac", "2", "-ar", str(SR), "-"],
                         check=True, stdin=subprocess.DEVNULL, capture_output=True).stdout
    audio = np.frombuffer(raw, "<f4").reshape(-1, 2).astype(float)
    audio *= 0.9 / max(1e-4, np.abs(audio).max())
    try:
        clap_at = json.loads(path.with_suffix(".json").read_text())["clap"]
    except (OSError, KeyError):
        clap_at = None
    offset = max(0.0, show.claps[0] - clap_at) if clap_at is not None and show.claps else 0.0
    tracks = [np.zeros(max(n, int(offset * SR) + len(audio))) for _ in range(2)]
    for track, channel in zip(tracks, audio.T):
        add(track, offset, channel)
        if show.shades:
            add(track, show.shades_at + 0.16, chiptune() * 2.5)
    return tracks


def write_wav(path, show, custom=None):
    n = int((show.total + 0.8) * SR)
    left, right = custom_tracks(custom, show, n) if custom else generated_tracks(show, n)
    pcm = np.stack([left, right], axis=1)
    pcm *= 0.92 / max(1e-4, np.abs(pcm).max())
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((pcm * 32767).astype("<i2").tobytes())


def generated_tracks(show, n):
    dry = np.zeros(n)
    for i, t in enumerate(show.claps):
        add(dry, t, clap(i + 1))
    left = dry + 0.45 * reverb(dry, 0)
    right = 0.9 * (dry + 0.45 * reverb(dry, 23))
    for track in (left, right):
        add(track, show.freeze_at, boom())
        if show.shades:
            add(track, show.shades_at + 0.16, chiptune())
    return left, right
