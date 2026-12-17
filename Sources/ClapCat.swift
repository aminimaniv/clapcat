// ClapCat — a real meme cat or dog, cut out of its GIF, pops up at the bottom of your screen
// and gives you a sarcastic clap. Then: freeze frame, dramatic zoom, deal-with-it shades.
//
// Memes live in memes/ (bundled into the app) and in ~/Library/Application Support/ClapCat/memes.
// Build with ./build.sh, then run:  clapcat "wow. it compiled."

import AppKit
import AVFoundation
import SwiftUI

// MARK: - Command line

struct Config {
    var message: String = Config.roasts.randomElement()!
    var memeFilter: String?
    var loops: Int?
    var muted = false
    var noShades = false
    var prepare = false
    var list = false
    var snapshotPath: String?
    var snapshotTimes: [Double] = [0.2, 1.0, 3.3, 3.6, 4.4]
    var iconPath: String?

    static let roasts = [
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

    static let usage = """
    clapcat — a meme cat or dog pops up and claps for you, sarcastically 👏

    usage: clapcat [message] [--cat | --dog | --meme NAME] [--loops N] [--mute] [--no-text] [--no-shades]

      message       meme caption (default: a random developer roast)
      --cat, --dog  pick the animal (default: alternates)
      --meme NAME   a specific meme, by file name
      --loops N     how many times to play the clip
      --mute        no sound
      --no-text     no caption
      --no-shades   skip the deal-with-it ending
      --list        list the memes it knows about
      --prepare     cut out every meme now (otherwise done on first use)

    Add your own: drop GIF / WebP / MP4 / MOV files in
      ~/Library/Application Support/ClapCat/memes
    Name them cat-….gif or dog-….gif so the cat/dog switch knows which is which.
    """

    static func parse(_ args: [String]) -> Config {
        var c = Config()
        var words: [String] = []
        var i = 1
        func value() -> String? {
            i += 1
            return i < args.count ? args[i] : nil
        }
        while i < args.count {
            let a = args[i]
            switch a {
            case "--cat": c.memeFilter = "cat"
            case "--dog": c.memeFilter = "dog"
            case "--meme": c.memeFilter = value()?.lowercased()
            case "--loops": if let v = value(), let n = Int(v) { c.loops = min(20, max(1, n)) }
            case "--mute", "-m": c.muted = true
            case "--no-text": c.message = ""
            case "--no-shades": c.noShades = true
            case "--prepare": c.prepare = true
            case "--list": c.list = true
            case "--snapshot": c.snapshotPath = value()
            case "--at":
                if let v = value() { c.snapshotTimes = v.split(separator: ",").compactMap { Double($0) } }
            case "--icon": c.iconPath = value()
            case "-h", "--help":
                print(usage)
                exit(0)
            default:
                if a.hasPrefix("-psn_") {
                    // Old Finder launch argument: ignore.
                } else if a.hasPrefix("-NS") || a.hasPrefix("-Apple") {
                    _ = value() // AppKit defaults passed as "-Key value": ignore both.
                } else {
                    words.append(a)
                }
            }
            i += 1
        }
        if !words.isEmpty { c.message = words.joined(separator: " ") }
        return c
    }
}

// MARK: - Helpers

@inline(__always) func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }
func easeOutBack(_ x: Double) -> Double {
    let c1 = 1.70158, c3 = c1 + 1
    return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
}
func easeInBack(_ x: Double) -> Double {
    let c1 = 1.70158, c3 = c1 + 1
    return c3 * x * x * x - c1 * x * x
}
func easeOutCubic(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
func easeOutBounce(_ x: Double) -> Double {
    let n1 = 7.5625, d1 = 2.75
    if x < 1 / d1 { return n1 * x * x }
    if x < 2 / d1 { let x = x - 1.5 / d1; return n1 * x * x + 0.75 }
    if x < 2.5 / d1 { let x = x - 2.25 / d1; return n1 * x * x + 0.9375 }
    let x = x - 2.625 / d1
    return n1 * x * x + 0.984375
}

/// Deterministic noise in [0, 1).
func rnd(_ a: Int, _ b: Int) -> Double {
    var x = UInt64(bitPattern: Int64((a &* 73_856_093) ^ (b &* 19_349_663)))
    x ^= x >> 33
    x = x &* 0xff51_afd7_ed55_8ccd
    x ^= x >> 33
    return Double(x >> 11) / Double(UInt64(1) << 53)
}

// MARK: - Meme library

/// Optional settings next to a meme: memes/cat-2.json for memes/cat-2.gif.
struct MemeConfig: Codable {
    var from: Int?          // first frame of the part to loop
    var to: Int?            // last frame (inclusive)
    var loops: Int?
    var clapFrames: [Int]?  // frames where the paws meet; detected automatically if missing
    var freeze: Int?        // frame to freeze on at the end
}

enum Library {
    static var dirs: [URL] {
        var d: [URL] = []
        if let r = Bundle.main.resourceURL?.appendingPathComponent("memes") { d.append(r) }
        d.append(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClapCat/memes"))
        return d
    }

    static func all() -> [URL] {
        dirs.flatMap { dir in
            ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { Prep.mediaExtensions.contains($0.pathExtension.lowercased()) }
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func kind(_ url: URL) -> String {
        String(url.deletingPathExtension().lastPathComponent.lowercased().split(separator: "-").first ?? "")
    }

    static func config(for url: URL) -> MemeConfig {
        let json = url.deletingPathExtension().appendingPathExtension("json")
        guard let data = try? Data(contentsOf: json) else { return MemeConfig() }
        return (try? JSONDecoder().decode(MemeConfig.self, from: data)) ?? MemeConfig()
    }

    /// Alternates between animals (cat, dog, …) and never repeats the same clip twice in a row.
    static func pick(filter: String?) -> URL? {
        let memes = all()
        if let filter {
            let matches = memes.filter { $0.lastPathComponent.lowercased().hasPrefix(filter) }
            return matches.randomElement()
        }
        let defaults = UserDefaults.standard
        let lastKind = defaults.string(forKey: "lastKind")
        let lastFile = defaults.string(forKey: "lastFile")
        var pool = memes.filter { kind($0) != lastKind }
        if pool.isEmpty { pool = memes.filter { $0.lastPathComponent != lastFile } }
        if pool.isEmpty { pool = memes }
        guard let choice = pool.randomElement() else { return nil }
        defaults.set(kind(choice), forKey: "lastKind")
        defaults.set(choice.lastPathComponent, forKey: "lastFile")
        return choice
    }
}

// MARK: - The show: what plays when

struct Show {
    let meme: Meme
    let sequence: [Int]     // frame indices in play order
    let starts: [Double]    // when each entry of `sequence` starts
    let playDur: Double
    let claps: [Double]     // seconds from launch
    let freezeFrame: Int
    let still: Bool         // a single image: it bounces instead
    let shades: Bool

    var freezeAt: Double { playDur }
    var shadesAt: Double { freezeAt + 0.4 }
    var exitAt: Double { freezeAt + (shades ? 1.9 : 0.9) }
    var exitDur: Double { 0.45 }
    var total: Double { exitAt + exitDur + 0.1 }

    init(meme: Meme, config: MemeConfig, loops: Int?, shades: Bool) {
        self.meme = meme
        self.shades = shades
        let n = meme.frames.count
        let from = min(max(0, config.from ?? 0), n - 1)
        let to = min(max(from, config.to ?? n - 1), n - 1)
        let segment = Array(from...to)
        let segDur = segment.reduce(0) { $0 + meme.meta.delays[$1] }
        still = n == 1

        if still {
            sequence = [0]
            starts = [0]
            playDur = 3.4
            claps = (0..<5).map { 0.5 + Double($0) * 0.6 }
            freezeFrame = 0
            return
        }

        let count = loops ?? config.loops ?? (segDur < 2 ? max(1, Int((3.2 / segDur).rounded())) : 1)
        var seq: [Int] = [], st: [Double] = []
        var t = 0.0
        for _ in 0..<count {
            for f in segment {
                seq.append(f)
                st.append(t)
                t += meme.meta.delays[f]
            }
        }
        sequence = seq
        starts = st
        playDur = t

        var clapTimes: [Double] = []
        if let frames = config.clapFrames {
            for (i, f) in seq.enumerated() where frames.contains(f) { clapTimes.append(st[i]) }
        } else {
            let found = Prep.detectClaps(widths: segment.map { meme.meta.widths[$0] },
                                         delays: segment.map { meme.meta.delays[$0] }, looping: count > 1)
            for k in 0..<count { clapTimes += found.map { $0 + Double(k) * segDur } }
            if clapTimes.isEmpty {
                // Nothing that looks like a clap: clap to a steady beat rather than stay silent.
                clapTimes = Array(stride(from: 0.4, to: max(0.5, t - 0.2), by: 0.55))
            }
        }
        claps = clapTimes
        freezeFrame = min(max(0, config.freeze ?? seq.last ?? 0), n - 1)
    }

    func frame(at t: Double) -> Int {
        if t >= freezeAt { return freezeFrame }
        var lo = 0, hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= t { lo = mid } else { hi = mid - 1 }
        }
        return sequence[max(0, lo)]
    }

    /// Eyes on the freeze frame, or the closest frame where they were found.
    var freezeEyes: EyePair? {
        let eyes = meme.meta.eyes
        for d in 0..<eyes.count {
            for i in [freezeFrame - d, freezeFrame + d] where i >= 0 && i < eyes.count {
                if let e = eyes[i] { return e }
            }
        }
        return nil
    }
}

// MARK: - Caption layout

/// Meme caption: Impact, all caps, shrunk or split over two lines to fit.
struct Caption {
    var lines: [String]
    var size: CGFloat

    static func width(_ s: String, _ size: CGFloat) -> CGFloat {
        let font = NSFont(name: "Impact", size: size) ?? .boldSystemFont(ofSize: size)
        return NSAttributedString(string: s, attributes: [.font: font]).size().width
    }

    static func layout(_ text: String, maxW: CGFloat = Layout.w - 40) -> Caption {
        let s = text.uppercased()
        if s.isEmpty { return Caption(lines: [], size: 0) }
        for size in stride(from: CGFloat(42), through: 30, by: -2) where width(s, size) <= maxW {
            return Caption(lines: [s], size: size)
        }
        let words = s.split(separator: " ").map(String.init)
        guard words.count > 1 else { return Caption(lines: [s], size: 26) }
        var best = (index: 1, width: CGFloat.infinity)
        for i in 1..<words.count {
            let w = max(width(words[..<i].joined(separator: " "), 40), width(words[i...].joined(separator: " "), 40))
            if w < best.width { best = (i, w) }
        }
        let lines = [words[..<best.index].joined(separator: " "), words[best.index...].joined(separator: " ")]
        for size in stride(from: CGFloat(40), through: 22, by: -2) where lines.allSatisfy({ width($0, size) <= maxW }) {
            return Caption(lines: lines, size: size)
        }
        return Caption(lines: lines, size: 22)
    }
}

// MARK: - Drawing

enum Layout {
    static let w: CGFloat = 600
    static let h: CGFloat = 580
    static let maxSticker = CGSize(width: 540, height: 400)
}

let shadePattern = [
    "########################",
    ".#WW#######..#WW#######.",
    "..#WW#####....#WW#####..",
    "...######......######...",
]

/// Pixel "deal with it" sunglasses, dropping onto the eyes (coordinates in sticker pixels).
func drawShades(_ g: GraphicsContext, _ e: EyePair, progress: CGFloat, dropFrom: CGFloat) {
    let dist = hypot(e.r.x - e.l.x, e.r.y - e.l.y)
    let px = dist / 12 // the lenses' centres are 12 pixels apart
    let mid = P((e.l.x + e.r.x) / 2, (e.l.y + e.r.y) / 2)
    var c = g
    c.translateBy(x: mid.x, y: mid.y - (1 - progress) * dropFrom)
    c.rotate(by: .radians(Double(atan2(e.r.y - e.l.y, e.r.x - e.l.x))))
    var dark = Path(), shine = Path()
    for (r, row) in shadePattern.enumerated() {
        for (col, ch) in row.enumerated() where ch != "." {
            let rect = CGRect(x: (CGFloat(col) - 12) * px, y: (CGFloat(r) - 1.6) * px, width: px * 1.04, height: px * 1.04)
            dark.addRect(rect)
            if ch == "W" { shine.addRect(rect) }
        }
    }
    c.fill(dark, with: .color(Color(white: 0.03)))
    c.fill(shine, with: .color(.white))
}

struct MemeScene: View {
    let t: Double
    let show: Show
    let images: [Image]
    let cap: Caption

    var body: some View {
        Canvas { g, _ in render(g) }
            .frame(width: Layout.w, height: Layout.h)
    }

    func render(_ g: GraphicsContext) {
        let m = show.meme.meta
        let w = CGFloat(m.width), h = CGFloat(m.height)
        let s = min(Layout.maxSticker.width / w, Layout.maxSticker.height / h)
        let sw = w * s, sh = h * s

        // Pop up from below, sink back at the end.
        let enter = easeOutBack(clamp01(t / 0.45))
        let exit = easeInBack(clamp01((t - show.exitAt) / show.exitDur))
        var dy = CGFloat((1 - enter) * Double(sh + 40) + exit * Double(sh + 120))
        var dx: CGFloat = 0

        // The freeze: dramatic zoom on the face, with a little shake.
        let face = show.freezeEyes.map { P(($0.l.x + $0.r.x) / 2, ($0.l.y + $0.r.y) / 2) } ?? P(w / 2, h * 0.25)
        let zoom = 1 + 0.2 * CGFloat(easeOutCubic(clamp01((t - show.freezeAt) / 0.16)))
        let sinceFreeze = t - show.freezeAt
        if sinceFreeze >= 0 && sinceFreeze < 0.3 {
            let k = Int(t * 50), amp = CGFloat(9 * (1 - sinceFreeze / 0.3))
            dx += CGFloat(rnd(k, 1) - 0.5) * amp
            dy += CGFloat(rnd(k, 2) - 0.5) * amp
        }

        // A still image bounces on each clap instead.
        var squash: CGFloat = 0
        if show.still {
            for c in show.claps where t >= c { squash = CGFloat(0.14 * exp(-(t - c) * 11)) }
        }

        var c = g
        c.translateBy(x: (Layout.w - sw) / 2 + dx, y: Layout.h - sh - 4 + dy)
        c.scaleBy(x: s, y: s)
        // Squash about the feet.
        c.translateBy(x: w / 2, y: h)
        c.scaleBy(x: 1 + squash, y: 1 - squash * 0.7)
        c.translateBy(x: -w / 2, y: -h)
        // Zoom about the face.
        c.translateBy(x: face.x, y: face.y)
        c.scaleBy(x: zoom, y: zoom)
        c.translateBy(x: -face.x, y: -face.y)

        let image = images[show.frame(at: t)]
        c.drawLayer { layer in
            layer.addFilter(.shadow(color: .black.opacity(0.45), radius: 8 / s, x: 0, y: 4 / s))
            layer.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }

        if show.shades, t >= show.shadesAt, let eyes = show.freezeEyes {
            drawShades(c, eyes, progress: CGFloat(easeOutBounce(clamp01((t - show.shadesAt) / 0.45))),
                       dropFrom: face.y + 600)
        }

        caption(g)
        subtitles(g)
    }

    func caption(_ g: GraphicsContext) {
        guard !cap.lines.isEmpty else { return }
        let on = clamp01((t - 0.3) / 0.1) * (1 - clamp01((t - show.exitAt) / 0.25))
        guard on > 0 else { return }
        var c = g
        c.opacity = on
        let font = Font.custom("Impact", size: cap.size)
        let lineH = cap.size * 1.12
        for (i, line) in cap.lines.enumerated() {
            let y = 22 + lineH * (CGFloat(i) + 0.5)
            let outline = c.resolve(Text(line).font(font).foregroundColor(.black))
            let fill = c.resolve(Text(line).font(font).foregroundColor(.white))
            for k in 0..<12 {
                let a = Double(k) / 12 * 2 * .pi
                c.draw(outline, at: P(Layout.w / 2 + cos(a) * 3, y + sin(a) * 3), anchor: .center)
            }
            c.draw(fill, at: P(Layout.w / 2, y), anchor: .center)
        }
    }

    /// Closed captions, the way a streaming service would describe the scene.
    func subtitles(_ g: GraphicsContext) {
        let s: String
        if t >= 0.4 && t < show.freezeAt {
            s = "[sarcastic clapping]"
        } else if t >= show.freezeAt && t < show.exitAt {
            s = show.shades && t >= show.shadesAt ? "[deal with it]" : "[dramatic zoom]"
        } else {
            return
        }
        let text = g.resolve(Text(s).font(.system(size: 16, weight: .semibold, design: .monospaced)).foregroundColor(.white))
        let size = text.measure(in: CGSize(width: Layout.w, height: 40))
        let rect = CGRect(x: Layout.w / 2 - size.width / 2 - 10, y: Layout.h - 34 - size.height / 2 - 4,
                          width: size.width + 20, height: size.height + 8)
        g.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(.black.opacity(0.8)))
        g.draw(text, at: P(rect.midX, rect.midY), anchor: .center)
    }
}

struct LiveScene: View {
    let start: Date
    let show: Show
    let images: [Image]
    let cap: Caption

    var body: some View {
        TimelineView(.animation) { tl in
            MemeScene(t: tl.date.timeIntervalSince(start), show: show, images: images, cap: cap)
        }
    }
}

func swiftUIImages(_ meme: Meme) -> [Image] {
    meme.frames.map { Image(decorative: $0, scale: 1).interpolation(.high) }
}

/// App icon: the cat on its freeze frame, shades on.
struct IconView: View {
    let show: Show?

    var body: some View {
        Canvas { g, _ in
            let tile = Path(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerRadius: 185)
            g.fill(tile, with: .linearGradient(
                Gradient(colors: [Color(red: 0.22, green: 0.10, blue: 0.42), Color(red: 0.86, green: 0.36, blue: 0.47)]),
                startPoint: P(512, 100), endPoint: P(512, 924)))
            guard let show else { return }
            var c = g
            c.clip(to: tile)
            let m = show.meme.meta
            let w = CGFloat(m.width), h = CGFloat(m.height)
            let face = show.freezeEyes.map { P(($0.l.x + $0.r.x) / 2, ($0.l.y + $0.r.y) / 2) } ?? P(w / 2, h * 0.25)
            let s = 1000 / h
            // Face in the upper middle of the tile; the body runs off the bottom.
            c.translateBy(x: 512 - face.x * s, y: 400 - face.y * s)
            c.scaleBy(x: s, y: s)
            c.draw(Image(decorative: show.meme.frames[show.freezeFrame], scale: 1).interpolation(.high),
                   in: CGRect(x: 0, y: 0, width: w, height: h))
            if let e = show.freezeEyes { drawShades(c, e, progress: 1, dropFrom: 0) }
        }
        .frame(width: 1024, height: 1024)
    }
}

// MARK: - Sound

/// Synthesises the soundtrack up front and hands it to AVAudioPlayer as an in-memory WAV,
/// so it starts in sync with the picture: claps in a big empty hall, a deep boom on the
/// freeze frame, an 8-bit sting when the shades land.
enum ClapAudio {
    static let sr = 44_100.0

    struct SplitMix {
        var s: UInt64
        mutating func next() -> UInt64 {
            s &+= 0x9E37_79B9_7F4A_7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(UInt64(1) << 53) }
        mutating func signed() -> Double { unit() * 2 - 1 }
    }

    static func wav(for show: Show) -> Data {
        let n = Int((show.total + 0.8) * sr)
        var L = [Float](repeating: 0, count: n)
        var R = [Float](repeating: 0, count: n)

        var cL = [Float](repeating: 0, count: n)
        var cR = [Float](repeating: 0, count: n)
        for (k, t) in show.claps.enumerated() {
            clap(&cL, &cR, at: t, gl: 1.0, gr: 0.9, seed: UInt64(k + 1))
        }
        let rl = reverb(cL, feedback: 0.84, spread: 0)
        let rr = reverb(cR, feedback: 0.84, spread: 23)
        for i in 0..<n {
            L[i] = cL[i] + 0.45 * rl[i]
            R[i] = cR[i] + 0.45 * rr[i]
        }

        boom(&L, &R, at: show.freezeAt)
        if show.shades { chiptune(&L, &R, at: show.shadesAt + 0.16) }

        var peak: Float = 1e-4
        for i in 0..<n { peak = max(peak, abs(L[i]), abs(R[i])) }
        let gain = 0.92 / peak

        var pcm = [Int16](repeating: 0, count: n * 2)
        for i in 0..<n {
            pcm[2 * i] = Int16(max(-1, min(1, L[i] * gain)) * 32_767)
            pcm[2 * i + 1] = Int16(max(-1, min(1, R[i] * gain)) * 32_767)
        }

        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(n * 4)
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16)
        u16(1); u16(2); u32(UInt32(sr)); u32(UInt32(sr) * 4); u16(4); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(bytes)
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    /// A hand clap: three quick bursts of band-passed noise and a short tail.
    static func clap(_ L: inout [Float], _ R: inout [Float], at t0: Double, gl: Float, gr: Float, seed: UInt64) {
        var rng = SplitMix(s: seed &* 0x2545_F491_4F6C_DD1D)
        let start = Int(t0 * sr), len = Int(0.25 * sr)

        let f0 = 900 + 600 * rng.unit(), q = 0.8
        let w0 = 2 * Double.pi * f0 / sr, alpha = sin(w0) / (2 * q), a0 = 1 + alpha
        let b0 = alpha / a0, b2 = -alpha / a0, a1 = -2 * cos(w0) / a0, a2 = (1 - alpha) / a0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

        let bursts = [0.0, 0.009 + 0.003 * rng.unit(), 0.018 + 0.004 * rng.unit()]
        let tailStart = bursts[2] + 0.004, tailTau = 0.045 + 0.03 * rng.unit()
        let level = 0.85 + 0.3 * rng.unit()

        for i in 0..<len {
            let idx = start + i
            guard idx >= 0, idx < L.count else { continue }
            let tt = Double(i) / sr
            var env = 0.0
            for b in bursts where tt >= b { env += exp(-(tt - b) / 0.0028) }
            if tt >= tailStart { env += 0.7 * exp(-(tt - tailStart) / tailTau) }
            let x = rng.signed() * env
            let y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            let s = Float((y * 2.4 + x * 0.12) * level)
            L[idx] += s * gl
            R[idx] += s * gr
        }
    }

    /// Small Schroeder reverb (parallel damped combs into allpasses). Returns the wet signal.
    static func reverb(_ x: [Float], feedback: Float, spread: Int) -> [Float] {
        var out = [Float](repeating: 0, count: x.count)
        let damp: Float = 0.3
        for d in [1116, 1188, 1277, 1356, 1422, 1491] {
            var buf = [Float](repeating: 0, count: d + spread)
            var idx = 0, lp: Float = 0
            for i in 0..<x.count {
                let y = buf[idx]
                lp = y * (1 - damp) + lp * damp
                buf[idx] = x[i] + lp * feedback
                idx += 1
                if idx == buf.count { idx = 0 }
                out[i] += y / 6
            }
        }
        for d in [556, 441, 341] {
            var buf = [Float](repeating: 0, count: d + spread)
            var idx = 0
            for i in 0..<out.count {
                let b = buf[idx]
                buf[idx] = out[i] + b * 0.5
                out[i] = b - out[i]
                idx += 1
                if idx == buf.count { idx = 0 }
            }
        }
        return out
    }

    /// A deep, slightly distorted boom for the dramatic zoom.
    static func boom(_ L: inout [Float], _ R: inout [Float], at t0: Double) {
        var rng = SplitMix(s: 99)
        let start = Int(t0 * sr), len = Int(1.1 * sr)
        var phase = 0.0
        for i in 0..<len {
            let idx = start + i
            guard idx >= 0, idx < L.count else { continue }
            let tt = Double(i) / sr
            phase += 2 * .pi * (42 + 70 * exp(-tt * 14)) / sr
            let env = min(1, tt / 0.003) * exp(-tt / 0.32)
            let body = tanh(3 * sin(phase)) * env * 1.1
            let thud = rng.signed() * exp(-tt / 0.012) * 0.5
            let s = Float(body + thud)
            L[idx] += s
            R[idx] += s
        }
    }

    /// A tiny square-wave "deal with it" fanfare.
    static func chiptune(_ L: inout [Float], _ R: inout [Float], at t0: Double) {
        let notes: [(Double, Double)] = [(523.25, 0.08), (659.25, 0.08), (783.99, 0.08), (1046.5, 0.3)]
        var st = t0
        for (j, (f, d)) in notes.enumerated() {
            let start = Int(st * sr), len = Int(d * sr)
            let last = j == notes.count - 1
            for i in 0..<len {
                let idx = start + i
                guard idx >= 0, idx < L.count else { continue }
                let tt = Double(i) / sr
                var env = min(1, tt / 0.003) * min(1, (d - tt) / 0.01)
                if last { env *= exp(-tt / 0.18) }
                let square: Double = sin(2 * .pi * f * tt) >= 0 ? 1 : -1
                let s = Float(square * env * 0.1)
                L[idx] += s
                R[idx] += s
            }
            st += d
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    let cfg: Config
    let show: Show
    var window: NSWindow?
    var player: AVAudioPlayer?

    init(cfg: Config, show: Show) {
        self.cfg = cfg
        self.show = show
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Show up on the screen the mouse is on, sitting on top of the Dock.
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main else { NSApp.terminate(nil); return }
        let vf = screen.visibleFrame
        let frame = CGRect(x: vf.midX - Layout.w / 2, y: vf.minY, width: Layout.w, height: Layout.h)

        let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = .screenSaver
        w.ignoresMouseEvents = true // clicks go straight through
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window = w

        if !cfg.muted {
            player = try? AVAudioPlayer(data: ClapAudio.wav(for: show), fileTypeHint: AVFileType.wav.rawValue)
            player?.prepareToPlay()
        }

        let images = swiftUIImages(show.meme)
        let cap = Caption.layout(cfg.message)
        let start = Date()
        w.contentView = NSHostingView(rootView: LiveScene(start: start, show: show, images: images, cap: cap))
        w.orderFrontRegardless()
        player?.play()

        DispatchQueue.main.asyncAfter(deadline: .now() + show.total) { NSApp.terminate(nil) }
    }
}

@MainActor
func savePNG(_ view: some View, to path: String) {
    let r = ImageRenderer(content: view)
    r.scale = 1
    guard let cg = r.cgImage,
          let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write(Data("could not render \(path)\n".utf8))
        exit(1)
    }
    do { try png.write(to: URL(fileURLWithPath: path)) } catch {
        FileHandle.standardError.write(Data("could not write \(path): \(error)\n".utf8))
        exit(1)
    }
}

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data("clapcat: \(msg)\n".utf8))
    exit(1)
}

@main
@MainActor
enum ClapCatMain {
    static func main() {
        let cfg = Config.parse(CommandLine.arguments)
        let log: (String) -> Void = { print($0) }

        if cfg.list {
            for url in Library.all() { print(url.path) }
            exit(0)
        }
        if cfg.prepare {
            for url in Library.all() where Prep.meme(for: url, log: log) == nil {
                print("  could not prepare \(url.lastPathComponent)")
            }
            exit(0)
        }
        if let path = cfg.iconPath {
            let url = Library.all().last { Library.kind($0) == "cat" }
            let show = url.flatMap { u in
                Prep.meme(for: u).map { Show(meme: $0, config: Library.config(for: u), loops: nil, shades: true) }
            }
            savePNG(IconView(show: show), to: path)
            exit(0)
        }

        guard let url = Library.pick(filter: cfg.memeFilter) else {
            fail(Library.all().isEmpty ? "no memes found; put a GIF in \(Library.dirs.last!.path)"
                                       : "no meme matches \"\(cfg.memeFilter ?? "")\"")
        }
        guard let meme = Prep.meme(for: url) else { fail("could not read \(url.lastPathComponent)") }
        let show = Show(meme: meme, config: Library.config(for: url), loops: cfg.loops, shades: !cfg.noShades)

        if let base = cfg.snapshotPath {
            let images = swiftUIImages(meme)
            let cap = Caption.layout(cfg.message)
            for t in cfg.snapshotTimes {
                let bg = Color(red: 0.20, green: 0.24, blue: 0.32)
                savePNG(MemeScene(t: t, show: show, images: images, cap: cap).background(bg),
                        to: "\(base)-\(meme.name)-\(String(format: "%.2f", t)).png")
            }
            print(meme.name, "claps at", show.claps.map { String(format: "%.2f", $0) },
                  "freeze at", String(format: "%.2f", show.freezeAt), "total", String(format: "%.2f", show.total))
            exit(0)
        }

        let app = NSApplication.shared
        let delegate = AppDelegate(cfg: cfg, show: show)
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
