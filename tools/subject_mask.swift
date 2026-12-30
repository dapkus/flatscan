// A trial outline proposer, for evaluation on the Mac only (not in the app): Apple's subject mask
// (VNGenerateForegroundInstanceMaskRequest). For each image path, writes one PNG per instance (white = subject,
// longest side MAXSIDE) into OUTDIR/<n>/<k>.png and prints a JSON line per photo with its timings.
// Build: swiftc -O tools/subject_mask.swift -o subject_mask. Scored by tools/subject_mask_score.py.
import Foundation
import Vision
import CoreImage
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 4 else { print("usage: subject_mask OUTDIR MAXSIDE image..."); exit(2) }
let out = URL(fileURLWithPath: args[1]); let maxSide = Double(args[2])!
let ctx = CIContext()
for (n, path) in args.dropFirst(3).enumerated() {
    let url = URL(fileURLWithPath: path)
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("{\"n\":\(n),\"error\":\"read\"}"); continue }
    let t0 = Date()
    let req = VNGenerateForegroundInstanceMaskRequest()
    let h = VNImageRequestHandler(cgImage: img, orientation: .up)
    var count = 0
    var err = ""
    do {
        try h.perform([req])
        let dir = out.appendingPathComponent(String(n))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let r = req.results?.first {
            let insts = Array(r.allInstances)
            let t1 = Date().timeIntervalSince(t0)
            for (k, i) in insts.enumerated() {
                let pb = try r.generateScaledMaskForImage(forInstances: IndexSet(integer: i), from: h)
                var ci = CIImage(cvPixelBuffer: pb)
                let s = maxSide / Double(max(img.width, img.height))
                ci = ci.transformed(by: CGAffineTransform(scaleX: s, y: s))
                let f = dir.appendingPathComponent("\(k).png")
                try ctx.writePNGRepresentation(of: ci, to: f, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
            }
            count = insts.count
            print("{\"n\":\(n),\"w\":\(img.width),\"h\":\(img.height),\"instances\":\(count),\"mask_s\":\(t1),\"all_s\":\(Date().timeIntervalSince(t0))}")
            continue
        }
    } catch { err = "\(error)" }
    print("{\"n\":\(n),\"w\":\(img.width),\"h\":\(img.height),\"instances\":0,\"mask_s\":\(Date().timeIntervalSince(t0)),\"error\":\"\(err.prefix(80))\"}")
}
