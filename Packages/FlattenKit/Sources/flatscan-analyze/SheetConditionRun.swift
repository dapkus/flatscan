import Foundation
import FlattenKit

// Hidden: `flatscan-analyze --sheet-condition <capture folder>...` prints, for each
// capture, the median SHARE, OFF and RMS1 of its frames in the first half second
// (repeated depth maps counted once) and the verdict (see SheetCondition.swift).
//   --window <s>        seconds from the first frame (default 0.5)
//   --each-frame        also print every frame's measures and time
//   --half              measure on the preview halved (320 wide), as a cheaper app might
//   --preview-dir <d>   where previews this platform cannot decode were converted
//                       to PPM: <d>/<capture folder name>/<preview name>.ppm

/// CPU time of this thread (the machine may be busy with other work).
private func threadCPUSeconds() -> Double {
    var t = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
    return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
}

/// Grey as OpenCV makes it from 8-bit RGB.
private func grey(_ image: RGB8Image) -> SheetLuma {
    let n = image.width * image.height
    var out = [Float](repeating: 0, count: n)
    image.pixels.withUnsafeBufferPointer { p in
        for i in 0..<n {
            let r = Int(p[3 * i]), g = Int(p[3 * i + 1]), b = Int(p[3 * i + 2])
            out[i] = Float((r * 4899 + g * 9617 + b * 1868 + 8192) >> 14)
        }
    }
    return SheetLuma(width: image.width, height: image.height, values: out)
}

private func halved(_ l: SheetLuma) -> SheetLuma {
    let w = l.width / 2, h = l.height / 2
    var v = [Float](repeating: 0, count: w * h)
    for y in 0..<h {
        for x in 0..<w {
            let i = 2 * y * l.width + 2 * x
            v[y * w + x] = (l.values[i] + l.values[i + 1] + l.values[i + l.width] + l.values[i + l.width + 1]) / 4
        }
    }
    return SheetLuma(width: w, height: h, values: v)
}

func runSheetCondition(folders: [String], window: Double, perFrame: Bool, half: Bool, previewDir: String?) {
    print("capture\tframes\tshare\toff\trms1\tverdict\tms_per_frame")
    for path in folders {
        let folder = URL(fileURLWithPath: path)
        let name = folder.lastPathComponent
        guard let capture = try? Capture(folder: folder) else {
            print("\(name)\t0\t\t\t\terror: no capture.json"); continue
        }
        let frames = capture.manifest.depthFrames
        guard let t0 = frames.first?.timestamp else { print("\(name)\t0\t\t\t\tno frames"); continue }
        var previous: [Float]?
        var readings: [SheetConditionReading] = []
        var seconds = 0.0
        for frame in frames {
            guard let raw = try? capture.depthMap(frame) else { continue }
            let depth = raw.map { $0.isFinite && $0 > 0 ? $0 : 0 }
            defer { previous = depth }
            if let previous, previous == depth { continue }
            guard frame.timestamp - t0 <= window, let preview = frame.previewFile else { continue }
            var image = ImageFiles.load(folder.appendingPathComponent(preview))
            if image == nil, let dir = previewDir {
                let stem = (preview as NSString).deletingPathExtension
                image = ImageFiles.load(URL(fileURLWithPath: dir).appendingPathComponent(name)
                    .appendingPathComponent(stem + ".ppm"))
            }
            guard let image else { FileHandle.standardError.write(Data("\(name): cannot read \(preview)\n".utf8)); continue }
            let luma = half ? halved(grey(image)) : grey(image)
            let d = SheetDepth(width: frame.depthWidth, height: frame.depthHeight, meters: depth,
                               confidence: capture.confidenceMap(frame), intrinsics: frame.intrinsics,
                               referenceWidth: frame.intrinsicsReferenceWidth,
                               referenceHeight: frame.intrinsicsReferenceHeight)
            let start = threadCPUSeconds()
            let r = SheetCondition.measure(luma: luma, depth: d)
            let took = threadCPUSeconds() - start
            seconds += took
            if perFrame {
                let s = r.map { String(format: "%.4f\t%.5f\t%.3f\t%@", $0.share, $0.off, $0.rms1MM ?? -1, $0.verdict.rawValue) } ?? "\t\t\tnone"
                print("  \(name)\t\(frame.index)\t\(s)\t\(String(format: "%.1f", took * 1000))")
            }
            if let r { readings.append(r) }
        }
        guard !readings.isEmpty else { print("\(name)\t0\t\t\t\tnone"); continue }
        let m = SheetConditionTracker.medians(readings)
        let v = SheetCondition.verdict(share: m.share, off: m.off, rms1MM: m.rms1)
        print(String(format: "%@\t%d\t%.4f\t%.5f\t%.3f\t%@\t%.1f", name, readings.count, m.share, m.off,
                     m.rms1 ?? -1, v.rawValue, seconds * 1000 / Double(readings.count)))
    }
}
