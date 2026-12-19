import XCTest
import FlattenKit
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// FlattenKit's maths functions come from one library on every platform (`Maths`, over
/// the vendored musl C in PortableMaths). Apple's libm and glibc differ in the last bit
/// for sin, cos, tan, atan, asin, acos, exp, log, pow and atan2, and the pipeline's
/// borderline decisions turn that into different pictures. These pin the results to the
/// bit: a million fixed inputs per function, hashed, the same hash on Linux and macOS.
final class MathsTests: XCTestCase {
    /// A fixed 64-bit LCG (Knuth's MMIX constants); the top 53 bits make a double in [0, 1).
    private struct LCG {
        var state: UInt64
        mutating func unit() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) * 0x1p-53
        }
        mutating func within(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }
    }

    /// FNV-1a, 64 bits, over each result's bit pattern; every NaN counts as one pattern
    /// (processors differ in the NaN they make, and no NaN reaches a picture).
    private struct Hash {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        mutating func add(_ x: Double) {
            var bits = x.isNaN ? Double.nan.bitPattern : x.bitPattern
            for _ in 0..<8 {
                h ^= bits & 0xff
                h = h &* 0x0000_0100_0000_01b3
                bits >>= 8
            }
        }
        var hex: String { String(h, radix: 16) }
    }

    private let count = 1_000_000

    /// One input per call: three in four in the range the pipeline uses, one in four
    /// across a wide range (large arguments take the long argument reduction).
    private func hash1(seed: UInt64, near: (Double, Double), wide: (Double, Double),
                       _ f: (Double) -> Double) -> String {
        var g = LCG(state: seed), h = Hash()
        for i in 0..<count {
            let x = i % 4 == 3 ? g.within(wide.0, wide.1) : g.within(near.0, near.1)
            h.add(f(x))
        }
        return h.hex
    }

    private func hash2(seed: UInt64, a: (Double, Double), b: (Double, Double),
                       _ f: (Double, Double) -> Double) -> String {
        var g = LCG(state: seed), h = Hash()
        for _ in 0..<count {
            let x = g.within(a.0, a.1)
            let y = g.within(b.0, b.1)
            h.add(f(x, y))
        }
        return h.hex
    }

    func testTheSameBitsOnEveryPlatform() {
        var got: [String: String] = [:]
        got["sin"] = hash1(seed: 1, near: (-8, 8), wide: (-1e6, 1e6), Maths.sin)
        got["cos"] = hash1(seed: 2, near: (-8, 8), wide: (-1e6, 1e6), Maths.cos)
        got["tan"] = hash1(seed: 3, near: (-2, 2), wide: (-1e6, 1e6), Maths.tan)
        got["asin"] = hash1(seed: 4, near: (-1, 1), wide: (-1.1, 1.1), Maths.asin)
        got["acos"] = hash1(seed: 5, near: (-1, 1), wide: (-1.1, 1.1), Maths.acos)
        got["atan"] = hash1(seed: 6, near: (-4, 4), wide: (-1e8, 1e8), Maths.atan)
        got["exp"] = hash1(seed: 7, near: (-20, 5), wide: (-750, 710), Maths.exp)
        got["log"] = hash1(seed: 8, near: (1e-3, 300), wide: (0, 1e12), Maths.log)
        got["atan2"] = hash2(seed: 9, a: (-3, 3), b: (-3, 3), Maths.atan2)
        got["pow"] = hash2(seed: 10, a: (0, 4), b: (-3, 3), Maths.pow)
        got["hypot"] = hash2(seed: 11, a: (-1e3, 1e3), b: (-1e3, 1e3), Maths.hypot)
        let want: [String: String] = [
            "sin": "ba43b6af9aa6a447", "cos": "957192e3ad094287", "tan": "d76c35f423216e4d",
            "asin": "6d963a961a6c6181", "acos": "53e42c24b9c1af73", "atan": "864c860baf43a129",
            "atan2": "beaef52cc683e0c7", "exp": "403c395efe6291d8", "log": "cd66a176a1e95c3b",
            "pow": "3fc1f53d46601eea", "hypot": "4ff637dc49070efb",
        ]
        for name in want.keys.sorted() {
            XCTAssertEqual(got[name], want[name], "\(name): the bits moved")
        }
        print("MathsTests hashes: " + got.keys.sorted().map { "\($0)=\(got[$0]!)" }.joined(separator: " "))
    }

    /// A few values to read beside the hashes: each is the correctly rounded answer.
    func testKnownValues() {
        XCTAssertEqual(Maths.exp(1), 2.718281828459045)
        XCTAssertEqual(Maths.log(2), 0.6931471805599453)
        XCTAssertEqual(4 * Maths.atan(1), Double.pi)
        XCTAssertEqual(Maths.sin(Double.pi), 1.2246467991473532e-16)
        XCTAssertEqual(Maths.cos(0), 1)
        XCTAssertEqual(Maths.pow(2, 0.5), 2.0.squareRoot())
        XCTAssertEqual(Maths.hypot(3, 4), 5)
        XCTAssertEqual(Maths.atan2(1, -1), 3 * Double.pi / 4)
        XCTAssertEqual(Maths.acos(-1), Double.pi)
        XCTAssertEqual(Maths.asin(1), Double.pi / 2)
        XCTAssertTrue(Maths.log(-1).isNaN)
        XCTAssertEqual(Maths.log(0), -Double.infinity)
        XCTAssertEqual(Maths.exp(1000), Double.infinity)
    }

    /// The vendored functions are accurate: under one unit in the last place of the true
    /// value everywhere sampled (atan2 under one and a half). The truth is the platform's 80-bit long double function
    /// (eleven more bits than a double), so this runs on x86-64 Linux only; the same C runs
    /// everywhere, as the hashes above show.
    func testWithinOneUlpOfTheTruth() throws {
        #if arch(x86_64) && os(Linux)
        func check(_ name: String, _ ours: (Double) -> Double, _ truth: (Float80) -> Float80,
                   _ lo: Double, _ hi: Double, within: Double = 1) {
            var g = LCG(state: 99), worst = 0.0
            for _ in 0..<100_000 {
                let x = g.within(lo, hi)
                let t = truth(Float80(x))
                let ulp = Double(t).ulp
                guard t.isFinite, ulp > 0 else { continue }
                worst = max(worst, Double(abs(Float80(ours(x)) - t) / Float80(ulp)))
            }
            print(String(format: "MathsTests: %@ worst %.3f ulp", name, worst))
            XCTAssertLessThan(worst, within, "\(name): \(worst) ulp from the truth")
        }
        check("sin", Maths.sin, { sinl($0) }, -10, 10)
        check("cos", Maths.cos, { cosl($0) }, -10, 10)
        check("tan", Maths.tan, { tanl($0) }, -1.5, 1.5)
        check("asin", Maths.asin, { asinl($0) }, -1, 1)
        check("acos", Maths.acos, { acosl($0) }, -1, 1)
        check("atan", Maths.atan, { atanl($0) }, -10, 10)
        check("exp", Maths.exp, { expl($0) }, -30, 30)
        check("log", Maths.log, { logl($0) }, 1e-6, 1e6)
        // The fixed arguments are the doubles nearest 0.7 and 1.7, given to the truth exactly.
        let seven: Double = 0.7, base: Double = 1.7
        // fdlibm's atan2 takes atan of the rounded y / x, so it is the one above one ulp:
        // 1.33 at worst here, on 641 of a million inputs at one or more (glibc's is 0.52).
        check("atan2", { Maths.atan2($0, seven) }, { atan2l($0, Float80(seven)) }, -3, 3, within: 1.5)
        check("pow", { Maths.pow(base, $0) }, { powl(Float80(base), $0) }, -20, 20)
        check("hypot", { Maths.hypot($0, 3.25) }, { hypotl($0, 3.25) }, -100, 100)
        #else
        throw XCTSkip("needs 80-bit long double (x86-64 Linux)")
        #endif
    }

    // MARK: no platform maths in FlattenKit's sources

    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Every transcendental the platform's libm offers (Double and Float spellings).
    /// sqrt, fabs, floor, round and fmod are exact by IEEE 754 and may be called freely.
    static let platformNames: [String] = {
        let base = ["sin", "cos", "tan", "asin", "acos", "atan", "atan2",
                    "sinh", "cosh", "tanh", "asinh", "acosh", "atanh",
                    "exp", "exp2", "expm1", "exp10", "log", "log2", "log10", "log1p", "logb",
                    "pow", "hypot", "cbrt", "erf", "erfc", "tgamma", "lgamma",
                    "sinpi", "cospi", "tanpi", "__sinpi", "__cospi", "__tanpi"]
        return base + base.map { $0 + "f" } + base.map { $0 + "l" }
    }()

    /// The calls a line of Swift makes to a platform transcendental: a bare `sin(` or a
    /// module-qualified `Foundation.sin(`. `Maths.sin(` and `x.log(` are not.
    static func platformCalls(in line: String) -> [String] {
        // Drop a trailing comment (a // that is not inside a string).
        var code = line
        var inString = false, prev: Character = " "
        for (i, c) in line.enumerated() {
            if c == "\"" { inString.toggle() }
            if !inString, c == "/", prev == "/" {
                code = String(line.prefix(i - 1))
                break
            }
            prev = c
        }
        var found: [String] = []
        let modules = ["Foundation", "Darwin", "Glibc", "Musl", "CoreGraphics", "Swift"]
        let names = Set(platformNames)
        let chars = Array(code)
        // Skip the text of string literals, but read the code in their "\(...)" interpolations.
        var i = 0, quoted = false, depth = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\\", i + 1 < chars.count, chars[i + 1] == "(" { quoted = false; depth = 1; i += 2; continue }
                if c == "\\" { i += 2; continue }
                if c == "\"" { quoted = false }
                i += 1; continue
            }
            if c == "\"" { quoted = true; i += 1; continue }
            if depth > 0, c == "(" { depth += 1 }
            if depth > 0, c == ")" { depth -= 1; if depth == 0 { quoted = true }; i += 1; continue }
            guard c.isLetter || c == "_" else { i += 1; continue }
            var j = i
            while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "_" { j += 1 }
            let word = String(chars[i..<j])
            var k = j
            while k < chars.count, chars[k] == " " { k += 1 }
            if names.contains(word), k < chars.count, chars[k] == "(" {
                let before: Character? = i > 0 ? chars[i - 1] : nil
                if before != "." {
                    found.append(word)
                } else {
                    // Qualified: allowed only when the qualifier is not a platform module.
                    var s = i - 1
                    while s > 0, chars[s - 1].isLetter || chars[s - 1].isNumber || chars[s - 1] == "_" { s -= 1 }
                    let qualifier = String(chars[s..<(i - 1)])
                    if modules.contains(qualifier) { found.append(qualifier + "." + word) }
                }
            }
            i = j
        }
        return found
    }

    func testTheScanSeesPlatformCalls() {
        XCTAssertEqual(Self.platformCalls(in: "let a = sin(x) + Maths.cos(y)"), ["sin"])
        XCTAssertEqual(Self.platformCalls(in: "let a = Foundation.exp (x)"), ["Foundation.exp"])
        XCTAssertEqual(Self.platformCalls(in: "let a = powf(x, 2) // pow(x)"), ["powf"])
        XCTAssertEqual(Self.platformCalls(in: "out.log.append(\"log(x)\"); r.log(1)"), [])
        XCTAssertEqual(Self.platformCalls(in: "print(\"a \\(exp(x)) b \\(Maths.exp(y)) log(\")"), ["exp"])
        XCTAssertEqual(Self.platformCalls(in: "let s = Maths.atan2(y, x) * hypot2(a)"), [])
    }

    func testFlattenKitCallsNoPlatformTranscendental() throws {
        var files: [URL] = []
        for dir in ["Sources/FlattenKit", "Sources/FlattenEval", "Sources/flatscan-analyze"] {
            let url = packageRoot.appendingPathComponent(dir)
            guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { continue }
            files += e.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        }
        files = files.filter { $0.lastPathComponent != "Maths.swift" }
        XCTAssertGreaterThan(files.count, 40, "found too few sources under \(packageRoot.path)")
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            for (n, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                for call in Self.platformCalls(in: String(line)) {
                    XCTFail("\(f.lastPathComponent):\(n + 1) calls \(call): use Maths.\(call.split(separator: ".").last!) so every platform gets the same bits")
                }
            }
        }
    }
}
