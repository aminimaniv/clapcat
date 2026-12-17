// Turns a meme (GIF, animated WebP/PNG, video or still image) into "sticker" frames:
// the animal cut out of its background with Vision, a white sticker border around it,
// plus where its eyes are (for the sunglasses) and when it claps (for the sound).
// The result is cached on disk, so this only runs once per meme.

import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

struct EyePair: Codable {
    var l: CGPoint
    var r: CGPoint
}

struct MemeMeta: Codable {
    var version = Prep.version
    var frameCount: Int
    var delays: [Double]
    var width: Int
    var height: Int
    var eyes: [EyePair?]   // per frame, in sticker pixel coordinates (top-left origin)
    var widths: [Double]   // per frame, silhouette width across the arms (for clap detection)
}

struct Meme {
    var name: String
    var frames: [CGImage]
    var meta: MemeMeta
    var duration: Double { meta.delays.reduce(0, +) }

    /// The frame showing at `t` seconds into the loop.
    func frameIndex(at t: Double) -> Int {
        guard frames.count > 1 else { return 0 }
        var x = t.truncatingRemainder(dividingBy: duration)
        if x < 0 { x += duration }
        for (i, d) in meta.delays.enumerated() {
            if x < d { return i }
            x -= d
        }
        return frames.count - 1
    }
}

enum Prep {
    static let version = 4
    static let mediaExtensions: Set<String> = ["gif", "webp", "png", "apng", "jpg", "jpeg", "heic", "mp4", "mov", "m4v"]
    static let ci = CIContext(options: [.cacheIntermediates: false])

    // MARK: Loading

    struct RawFrame {
        var image: CGImage
        var delay: Double
    }

    static func loadFrames(_ url: URL) -> [RawFrame] {
        let ext = url.pathExtension.lowercased()
        if ["mp4", "mov", "m4v"].contains(ext) { return loadVideo(url) }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [] }
        let n = CGImageSourceGetCount(src)
        var out: [RawFrame] = []
        for i in 0..<n {
            guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any] ?? [:]
            var delay = 0.1
            let dicts: [(CFString, CFString, CFString)] = [
                (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
                (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
                (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            ]
            for (key, unclamped, clamped) in dicts {
                if let d = props[key] as? [CFString: Any] {
                    delay = (d[unclamped] as? Double) ?? (d[clamped] as? Double) ?? delay
                }
            }
            out.append(RawFrame(image: img, delay: delay < 0.02 ? 0.1 : delay))
        }
        return out
    }

    static func loadVideo(_ url: URL) -> [RawFrame] {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        // Up to 8 seconds at 15 fps. Asking for the same frame twice (a slow video) makes the
        // previous frame last longer; past the end the last frame keeps coming back, so stop there.
        let fps = 15.0
        var out: [RawFrame] = []
        var t = 0.0, lastActual = -1.0
        while t < 8 {
            var actual = CMTime.zero
            guard let img = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: &actual)
            else { break }
            let a = CMTimeGetSeconds(actual)
            if a < t - 0.4 { break }
            if a == lastActual, !out.isEmpty {
                out[out.count - 1].delay += 1 / fps
            } else {
                out.append(RawFrame(image: img, delay: 1 / fps))
                lastActual = a
            }
            t += 1 / fps
        }
        // Stopped before 8 s: the video ended, so the repeats of its last frame were not real.
        if t < 8, !out.isEmpty { out[out.count - 1].delay = 1 / fps }
        return out
    }

    // MARK: Cutting out

    struct Cut {
        var image: CIImage   // the animal on a transparent background
        var mask: CIImage
        var eyes: EyePair?
    }

    /// Picks the instance that is most likely the animal: big and near the middle.
    static func mainInstance(_ obs: VNInstanceMaskObservation) -> Int? {
        let buf = obs.instanceMask
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        let w = CVPixelBufferGetWidth(buf), h = CVPixelBufferGetHeight(buf)
        let stride = CVPixelBufferGetBytesPerRow(buf)
        guard let base = CVPixelBufferGetBaseAddress(buf)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var count = [Int: Int](), sumX = [Int: Int]()
        for y in 0..<h {
            for x in 0..<w {
                let l = Int(base[y * stride + x])
                if l == 0 { continue }
                count[l, default: 0] += 1
                sumX[l, default: 0] += x
            }
        }
        return count.max { a, b in
            func score(_ e: (key: Int, value: Int)) -> Double {
                let cx = Double(sumX[e.key]!) / Double(e.value) / Double(w)
                return Double(e.value) * max(0.05, 1 - abs(cx - 0.5) * 1.6)
            }
            return score(a) < score(b)
        }?.key
    }

    static func cut(_ img: CGImage) -> Cut? {
        let req = VNGenerateForegroundInstanceMaskRequest()
        let pose = VNDetectAnimalBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: img)
        try? handler.perform([req, pose])
        guard let obs = req.results?.first, let label = mainInstance(obs),
              let buf = try? obs.generateScaledMaskForImage(forInstances: [label], from: handler) else { return nil }
        let mask = CIImage(cvPixelBuffer: buf)
        let image = CIImage(cgImage: img).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: mask,
        ])

        var eyes: EyePair?
        if let p = pose.results?.first,
           let l = try? p.recognizedPoint(.leftEye), let r = try? p.recognizedPoint(.rightEye),
           l.confidence > 0.2, r.confidence > 0.2 {
            let W = CGFloat(img.width), H = CGFloat(img.height)
            // Vision is bottom-left based; "left eye" is the animal's left, i.e. on our right.
            let a = P(l.location.x * W, (1 - l.location.y) * H), b = P(r.location.x * W, (1 - r.location.y) * H)
            eyes = a.x < b.x ? EyePair(l: a, r: b) : EyePair(l: b, r: a)
        }
        return Cut(image: image, mask: mask, eyes: eyes)
    }

    /// The mask as 8-bit greyscale rows, top row first.
    static func maskBytes(_ mask: CIImage, _ w: Int, _ h: Int) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: w * h)
        px.withUnsafeMutableBytes { raw in
            ci.render(mask, toBitmap: raw.baseAddress!, rowBytes: w, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                      format: .L8, colorSpace: nil)
        }
        return px
    }

    // MARK: Clap detection

    /// Where the paws meet: the silhouette is narrowest across the arms when the paws are together,
    /// with the arms spread out just before or just after.
    /// Returns times (seconds from the start of the clip) of those moments, one per clap.
    /// `looping`: the clip repeats, so its end runs into its start.
    static func detectClaps(widths: [Double], delays: [Double], looping: Bool) -> [Double] {
        let n = widths.count
        guard n > 4 else { return [] }
        func at(_ i: Int) -> Int? {
            if looping { return ((i % n) + n) % n }
            return i >= 0 && i < n ? i : nil
        }
        // Smooth a little.
        let s = (0..<n).map { i in
            (widths[at(i - 1) ?? i] + 2 * widths[i] + widths[at(i + 1) ?? i]) / 4
        }
        let lo = s.min()!, hi = s.max()!
        guard hi - lo > 1 else { return [] }
        var starts = [0.0]
        for d in delays.dropLast() { starts.append(starts.last! + d) }
        let total = delays.reduce(0, +)

        var picks: [Int] = []
        for i in 0..<n {
            guard let p = at(i - 1), let q = at(i + 1), s[i] <= s[p], s[i] < s[q] else { continue }
            // A real dip: arms clearly wider within a few frames of it.
            let around = (-4...4).compactMap { at(i + $0) }.map { s[$0] }.max() ?? s[i]
            if around - s[i] > (hi - lo) * 0.25 { picks.append(i) }
        }
        let times = picks.map { starts[$0] + delays[$0] / 2 }
        // Drop claps closer than 0.22 s (keep the first).
        var out: [Double] = []
        for t in times where out.last.map({ t - $0 > 0.22 }) ?? true { out.append(t) }
        if looping, let f = out.first, let l = out.last, out.count > 1, f + total - l < 0.22 { out.removeLast() }
        return out
    }

    /// Mean silhouette width over the "arms" band of the body.
    static func armWidth(_ px: [UInt8], _ w: Int, _ h: Int, top: Int, bottom: Int) -> Double {
        let bh = bottom - top
        guard bh > 10 else { return 0 }
        let y0 = top + Int(Double(bh) * 0.28), y1 = top + Int(Double(bh) * 0.62)
        var sum = 0.0, rows = 0.0
        for y in y0..<y1 {
            var minX = -1, maxX = -1
            for x in 0..<w where px[y * w + x] > 100 {
                if minX < 0 { minX = x }
                maxX = x
            }
            if minX >= 0 { sum += Double(maxX - minX); rows += 1 }
        }
        return rows > 0 ? sum / rows : 0
    }

    // MARK: Whole pipeline

    static func process(_ url: URL, border: CGFloat = 6, log: (String) -> Void = { _ in }) -> Meme? {
        let raw = loadFrames(url)
        guard let first = raw.first else { return nil }
        let W = first.image.width, H = first.image.height
        log("  \(raw.count) frames, \(W)×\(H)")

        var cuts: [Cut?] = []
        var masks: [[UInt8]] = []
        var minX = W, minY = H, maxX = 0, maxY = 0
        for (i, f) in raw.enumerated() {
            let c = (f.image.width == W && f.image.height == H) ? cut(f.image) : nil
            cuts.append(c)
            let px = c.map { maskBytes($0.mask, W, H) } ?? []
            masks.append(px)
            for y in 0..<H where !px.isEmpty {
                for x in 0..<W where px[y * W + x] > 60 {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            if i % 10 == 9 { log("  cut out \(i + 1)/\(raw.count)") }
        }
        guard maxX > minX, maxY > minY else {
            // Nothing could be cut out: use the frames as they are.
            log("  no subject found, using the frames uncut")
            return Meme(name: url.deletingPathExtension().lastPathComponent, frames: raw.map(\.image),
                        meta: MemeMeta(frameCount: raw.count, delays: raw.map(\.delay), width: W, height: H,
                                       eyes: Array(repeating: nil, count: raw.count),
                                       widths: Array(repeating: 0, count: raw.count)))
        }

        // Clap times from the arm-band width of each frame.
        var widths: [Double] = []
        for px in masks {
            if px.isEmpty { widths.append(widths.last ?? 0); continue }
            var top = H, bottom = 0
            for y in 0..<H {
                var any = false
                for x in 0..<W where px[y * W + x] > 100 { any = true; break }
                if any { top = min(top, y); bottom = max(bottom, y) }
            }
            widths.append(armWidth(px, W, H, top: top, bottom: bottom))
        }
        let delays = raw.map(\.delay)

        // Crop every frame to the union of the silhouettes, leaving room for the border.
        let pad = Int(border) + 3
        let crop = CGRect(x: max(0, minX - pad), y: max(0, minY - pad),
                          width: min(W, maxX + pad + 1) - max(0, minX - pad),
                          height: min(H, maxY + pad + 1) - max(0, minY - pad))
        // Core Image is bottom-left based.
        let ciCrop = CGRect(x: crop.minX, y: CGFloat(H) - crop.maxY, width: crop.width, height: crop.height)

        var frames: [CGImage] = []
        var eyes: [EyePair?] = []
        for c in cuts {
            guard let c else {
                frames.append(frames.last ?? first.image)
                eyes.append(nil)
                continue
            }
            let grown = c.mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: border])
            let white = CIImage(color: .white).cropped(to: c.mask.extent)
                .applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: CIImage.empty(),
                    kCIInputMaskImageKey: grown,
                ])
            let sticker = c.image.composited(over: white).cropped(to: ciCrop)
                .transformed(by: CGAffineTransform(translationX: -ciCrop.minX, y: -ciCrop.minY))
            guard let cg = ci.createCGImage(sticker, from: CGRect(origin: .zero, size: crop.size),
                                            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
            frames.append(cg)
            eyes.append(c.eyes.map { EyePair(l: P($0.l.x - crop.minX, $0.l.y - crop.minY),
                                             r: P($0.r.x - crop.minX, $0.r.y - crop.minY)) })
        }

        let meta = MemeMeta(frameCount: frames.count, delays: delays, width: Int(crop.width), height: Int(crop.height),
                            eyes: eyes, widths: widths)
        log("  eyes found in \(eyes.compactMap { $0 }.count)/\(eyes.count) frames")
        return Meme(name: url.deletingPathExtension().lastPathComponent, frames: frames, meta: meta)
    }

    // MARK: Cache

    static var cacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ClapCat")
    }

    static func cacheDir(for url: URL) -> URL {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int) ?? 0
        let name = url.deletingPathExtension().lastPathComponent
        return cacheRoot.appendingPathComponent("\(name)-\(size)-v\(version)")
    }

    static func loadCached(_ url: URL) -> Meme? {
        let dir = cacheDir(for: url)
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
              let meta = try? JSONDecoder().decode(MemeMeta.self, from: data), meta.version == version else { return nil }
        var frames: [CGImage] = []
        for i in 0..<meta.frameCount {
            let f = dir.appendingPathComponent(String(format: "%03d.png", i))
            guard let src = CGImageSourceCreateWithURL(f as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            frames.append(img)
        }
        return Meme(name: url.deletingPathExtension().lastPathComponent, frames: frames, meta: meta)
    }

    static func save(_ meme: Meme, for url: URL) {
        let dir = cacheDir(for: url)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (i, img) in meme.frames.enumerated() {
            let f = dir.appendingPathComponent(String(format: "%03d.png", i))
            if let dest = CGImageDestinationCreateWithURL(f as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, img, nil)
                CGImageDestinationFinalize(dest)
            }
        }
        if let data = try? JSONEncoder().encode(meme.meta) {
            try? data.write(to: dir.appendingPathComponent("meta.json"))
        }
    }

    /// Cached result if there is one, otherwise process and cache.
    static func meme(for url: URL, log: (String) -> Void = { _ in }) -> Meme? {
        if let m = loadCached(url) { return m }
        log("preparing \(url.lastPathComponent)")
        guard let m = process(url, log: log) else { return nil }
        save(m, for: url)
        return m
    }
}
