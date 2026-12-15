// Finds print the reader skipped.
//
// Vision now and then skips a whole clean line. Reading the same picture
// again does not bring it back; reading the line's own strip does. This file
// finds the strips: ink that no line box covers and that looks like a row of
// letters. It reads nothing itself and knows nothing of Vision: grey pixels
// and boxes in, rows out. Foundation only, so it can be tried off the phone.

import Foundation

enum LineRecovery {
    struct Point {
        var x: Double
        var y: Double
    }

    /// A line the reader did give, in pixels of the grey picture.
    struct Mark {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        /// Top left, top right, bottom right, bottom left. Nil when the
        /// reader gave only the upright box.
        var corners: [Point]?
    }

    /// One connected piece of ink: its box and how many pixels it holds.
    struct Blob {
        var x: Int
        var y: Int
        var width: Int
        var height: Int
        var area: Int
    }

    /// Letters that stand on one baseline. `y1` and `base` are bottoms: one
    /// past the last row of ink.
    struct Band {
        var x0: Double
        var x1: Double
        var y0: Double
        var y1: Double
        var base: Double
        var count: Int
    }

    struct Found {
        /// The line height the search worked with, in pixels.
        var lineHeight: Double
        var bands: [Band]
        /// Bands on one baseline, joined. These are what to read again.
        var rows: [Band]
        /// Left and right ends of all the print, lines and bands together.
        var columnLeft: Double
        var columnRight: Double
    }

    // The rule's numbers. Lengths are in line heights.
    static let inkOffset = 15.0            // darker than its surroundings by this much, of 255
    static let ruleLength = 6.0            // a straight run this long is a ruled line, not print
    static let coverMargin = 0.35          // of the line's own height
    static let blobHeightLeast = 0.35
    static let blobHeightMost = 1.6
    static let blobWidthMost = 12.0
    static let blobAreaLeast = 0.02        // of a line height squared
    static let baselineSlack = 0.4
    static let gapMost = 3.0
    static let blobsLeast = 4
    static let spanLeast = 4.0
    static let rowSlack = 0.6

    // MARK: Line height

    /// The value a quarter of the way up the sorted list. A slanted line has
    /// a tall box, so the low end is the truer line height.
    static func quartile(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let place = 0.25 * Double(sorted.count - 1)
        let low = Int(place.rounded(.down))
        let high = min(sorted.count - 1, low + 1)
        let part = place - Double(low)
        return sorted[low] * (1 - part) + sorted[high] * part
    }

    // MARK: Pixels

    /// The picture turned `turnsClockwise` quarter turns clockwise.
    static func turned(_ pixels: [UInt8], width: Int, height: Int,
                       turnsClockwise: Int) -> (pixels: [UInt8], width: Int, height: Int) {
        let turns = ((turnsClockwise % 4) + 4) % 4
        guard turns != 0, pixels.count == width * height else { return (pixels, width, height) }
        let newWidth = turns == 2 ? width : height
        let newHeight = turns == 2 ? height : width
        var out = [UInt8](repeating: 0, count: pixels.count)
        for y in 0..<newHeight {
            for x in 0..<newWidth {
                let oldX: Int
                let oldY: Int
                switch turns {
                case 1: oldX = y; oldY = height - 1 - x
                case 2: oldX = width - 1 - x; oldY = height - 1 - y
                default: oldX = width - 1 - y; oldY = x
                }
                out[y * newWidth + x] = pixels[oldY * width + oldX]
            }
        }
        return (out, newWidth, newHeight)
    }

    /// 1 where a pixel is darker than the mean of the square round it by
    /// more than `inkOffset`. The square is about two line heights wide.
    static func ink(_ grey: [UInt8], width: Int, height: Int, lineHeight: Double) -> [UInt8] {
        guard width > 0, height > 0, grey.count == width * height else { return [] }
        let block = Int(max(15, 2 * lineHeight)) | 1
        let reach = block / 2
        let stride = width + 1
        var sums = [Int](repeating: 0, count: stride * (height + 1))
        for y in 0..<height {
            var row = 0
            for x in 0..<width {
                row += Int(grey[y * width + x])
                sums[(y + 1) * stride + x + 1] = sums[y * stride + x + 1] + row
            }
        }
        var out = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let top = max(0, y - reach)
            let bottom = min(height - 1, y + reach) + 1
            for x in 0..<width {
                let left = max(0, x - reach)
                let right = min(width - 1, x + reach) + 1
                let total = sums[bottom * stride + right] - sums[top * stride + right]
                    - sums[bottom * stride + left] + sums[top * stride + left]
                let mean = Double(total) / Double((bottom - top) * (right - left))
                if Double(grey[y * width + x]) <= mean - inkOffset {
                    out[y * width + x] = 1
                }
            }
        }
        return out
    }

    /// Clears every straight run of ink at least `length` pixels long, along
    /// rows or along columns: ruled lines and table borders.
    static func removeRuns(_ ink: inout [UInt8], width: Int, height: Int, length: Int, alongRows: Bool) {
        guard length > 1 else { return }
        let outer = alongRows ? height : width
        let inner = alongRows ? width : height
        for a in 0..<outer {
            var start = -1
            for b in 0...inner {
                let on = b < inner && ink[alongRows ? a * width + b : b * width + a] != 0
                if on {
                    if start < 0 { start = b }
                } else if start >= 0 {
                    if b - start >= length {
                        for c in start..<b {
                            ink[alongRows ? a * width + c : c * width + a] = 0
                        }
                    }
                    start = -1
                }
            }
        }
    }

    /// Clears the ink under each line already read, with a margin of
    /// `coverMargin` of the line's own height. A line with corners is cleared
    /// along its own slant; its upright box would blank the lines beside it.
    static func uncover(_ ink: inout [UInt8], width: Int, height: Int, marks: [Mark]) {
        func clearBox(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
            let left = max(0, Int(x0)), right = min(width, Int(x1))
            let top = max(0, Int(y0)), bottom = min(height, Int(y1))
            guard left < right, top < bottom else { return }
            for y in top..<bottom {
                for x in left..<right { ink[y * width + x] = 0 }
            }
        }
        for mark in marks {
            if let c = mark.corners, c.count == 4 {
                let l = Point(x: (c[0].x + c[3].x) / 2, y: (c[0].y + c[3].y) / 2)
                let r = Point(x: (c[1].x + c[2].x) / 2, y: (c[1].y + c[2].y) / 2)
                let tall = (hypot(c[0].x - c[3].x, c[0].y - c[3].y) + hypot(c[1].x - c[2].x, c[1].y - c[2].y)) / 2
                let long = hypot(r.x - l.x, r.y - l.y)
                if long > 1, tall > 0.5 {
                    let grow = coverMargin * tall
                    let half = tall / 2 + grow
                    let dx = (r.x - l.x) / long, dy = (r.y - l.y) / long
                    let xs = [l.x - dx * grow, r.x + dx * grow]
                    let ys = [l.y - dy * grow, r.y + dy * grow]
                    let left = max(0, Int(xs.min()! - half)), right = min(width, Int(xs.max()! + half) + 1)
                    let top = max(0, Int(ys.min()! - half)), bottom = min(height, Int(ys.max()! + half) + 1)
                    if left < right, top < bottom {
                        for y in top..<bottom {
                            for x in left..<right {
                                let px = Double(x) + 0.5 - l.x, py = Double(y) + 0.5 - l.y
                                let along = px * dx + py * dy
                                let across = abs(py * dx - px * dy)
                                if along >= -grow, along <= long + grow, across <= half {
                                    ink[y * width + x] = 0
                                }
                            }
                        }
                    }
                    continue
                }
            }
            let m = coverMargin * mark.height
            clearBox(mark.x - m, mark.y - m, mark.x + mark.width + m, mark.y + mark.height + m)
        }
    }

    /// Connected pieces of ink. Pixels that touch at a corner are one piece.
    static func blobs(_ ink: [UInt8], width: Int, height: Int) -> [Blob] {
        guard ink.count == width * height else { return [] }
        var seen = [Bool](repeating: false, count: ink.count)
        var out: [Blob] = []
        var stack: [Int] = []
        for start in 0..<ink.count where ink[start] != 0 && !seen[start] {
            var x0 = width, x1 = -1, y0 = height, y1 = -1, area = 0
            seen[start] = true
            stack.append(start)
            while let at = stack.popLast() {
                let x = at % width, y = at / width
                area += 1
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                for ny in max(0, y - 1)...min(height - 1, y + 1) {
                    for nx in max(0, x - 1)...min(width - 1, x + 1) {
                        let next = ny * width + nx
                        if ink[next] != 0 && !seen[next] {
                            seen[next] = true
                            stack.append(next)
                        }
                    }
                }
            }
            out.append(Blob(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1, area: area))
        }
        return out
    }

    // MARK: Grouping

    /// Letter-sized blobs gathered by the line they stand on. A band is kept
    /// when it holds at least `blobsLeast` blobs and spans `spanLeast` line
    /// heights.
    static func bands(_ blobs: [Blob], lineHeight h: Double) -> [Band] {
        let letters = blobs.filter { b in
            Double(b.height) >= blobHeightLeast * h && Double(b.height) <= blobHeightMost * h
                && Double(b.width) <= blobWidthMost * h && Double(b.area) >= blobAreaLeast * h * h
        }
        // By bottom edge; ties keep the order the blobs were found in.
        let sorted = letters.enumerated().sorted { a, b in
            let ba = a.element.y + a.element.height, bb = b.element.y + b.element.height
            return ba != bb ? ba < bb : a.offset < b.offset
        }.map { $0.element }
        var out: [Band] = []
        for b in sorted {
            let bottom = Double(b.y + b.height), left = Double(b.x), right = Double(b.x + b.width)
            var placed = false
            for i in out.indices {
                if abs(bottom - out[i].base) < baselineSlack * h
                    && left < out[i].x1 + gapMost * h && right > out[i].x0 - gapMost * h {
                    out[i].x0 = min(out[i].x0, left)
                    out[i].x1 = max(out[i].x1, right)
                    out[i].y0 = min(out[i].y0, Double(b.y))
                    out[i].y1 = max(out[i].y1, bottom)
                    out[i].count += 1
                    placed = true
                    break
                }
            }
            if !placed {
                out.append(Band(x0: left, x1: right, y0: Double(b.y), y1: bottom, base: bottom, count: 1))
            }
        }
        return out.filter { $0.count >= blobsLeast && $0.x1 - $0.x0 >= spanLeast * h }
    }

    /// Bands on one baseline joined into a row, top of the page first.
    static func rows(_ bands: [Band], lineHeight h: Double) -> [Band] {
        var out: [Band] = []
        for band in bands.sorted(by: { $0.base < $1.base }) {
            if let last = out.last, abs(band.base - last.base) < rowSlack * h {
                out[out.count - 1].y0 = min(last.y0, band.y0)
                out[out.count - 1].y1 = max(last.y1, band.y1)
                out[out.count - 1].x0 = min(last.x0, band.x0)
                out[out.count - 1].x1 = max(last.x1, band.x1)
                out[out.count - 1].count += band.count
            } else {
                out.append(band)
            }
        }
        return out
    }

    /// The whole search. `heights` are the box heights of the lines that hold
    /// real text (three letters or digits and up); `marks` are all the lines.
    /// Nil when there is no line to take a height from, or print too small
    /// to judge at this size.
    static func find(grey: [UInt8], width: Int, height: Int, marks: [Mark], heights: [Double]) -> Found? {
        guard let h = quartile(heights), h >= 4, grey.count == width * height, width > 0, height > 0 else {
            return nil
        }
        var map = ink(grey, width: width, height: height, lineHeight: h)
        removeRuns(&map, width: width, height: height, length: Int(ruleLength * h), alongRows: true)
        removeRuns(&map, width: width, height: height, length: Int(ruleLength * h), alongRows: false)
        uncover(&map, width: width, height: height, marks: marks)
        let found = bands(blobs(map, width: width, height: height), lineHeight: h)
        let joined = rows(found, lineHeight: h)
        let lefts = marks.map { $0.x } + found.map { $0.x0 }
        let rights = marks.map { $0.x + $0.width } + found.map { $0.x1 }
        let left = max(0, (lefts.min() ?? 0) - h)
        let right = min(Double(width), (rights.max() ?? Double(width)) + h)
        return Found(lineHeight: h, bands: found, rows: joined, columnLeft: left, columnRight: right)
    }

    // MARK: Is a reading worth adding

    /// Runs of spaces and line ends become one space.
    static func plain(_ text: String) -> String {
        text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }).joined(separator: " ")
    }

    static func lettersAndDigits(_ text: String) -> Int {
        text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
    }

    /// Fewest edits that turn `needle` into some stretch of `hay`.
    static func edits(_ needle: String, within hay: String) -> Int {
        let n = Array(needle.unicodeScalars), m = Array(hay.unicodeScalars)
        if n.isEmpty { return 0 }
        var prev = [Int](repeating: 0, count: m.count + 1)
        var cur = prev
        for i in 1...n.count {
            cur[0] = i
            let c = n[i - 1]
            if !m.isEmpty {
                for j in 1...m.count {
                    cur[j] = min(prev[j - 1] + (m[j - 1] == c ? 0 : 1), prev[j] + 1, cur[j - 1] + 1)
                }
            }
            swap(&prev, &cur)
        }
        return prev.min() ?? n.count
    }

    /// Bar codes and pictures read as strings like "Phaaleupolhal". A reading
    /// passes only with no letters from outside ASCII and no upright bar, and
    /// with either a real word of three letters or more, or four digits and
    /// more digits than letters (an amount, a date, a number).
    static func looksLikeText(_ text: String, isWord: (String) -> Bool) -> Bool {
        for scalar in text.unicodeScalars {
            if scalar == "|" { return false }
            if scalar.value > 127 && CharacterSet.letters.contains(scalar) { return false }
        }
        var word = ""
        var digits = 0, letters = 0
        var hasWord = false
        func close() {
            if word.count >= 3 && !hasWord && isWord(word.lowercased()) { hasWord = true }
            word = ""
        }
        for scalar in text.unicodeScalars {
            let v = scalar.value
            let isLetter = (v >= 65 && v <= 90) || (v >= 97 && v <= 122)
            if isLetter {
                word.unicodeScalars.append(scalar)
            } else {
                close()
            }
            if v >= 48 && v <= 57 { digits += 1 }
            if CharacterSet.letters.contains(scalar) { letters += 1 }
        }
        close()
        return hasWord || (digits >= 4 && digits > letters)
    }

    /// True when a reading should join the text: three letters or digits,
    /// not already there (more than a quarter of it would have to change to
    /// match any stretch of `already`), and it looks like text.
    static func isNew(_ text: String, already: String, isWord: (String) -> Bool) -> Bool {
        let t = plain(text)
        guard lettersAndDigits(t) >= 3 else { return false }
        if Double(edits(t, within: already)) <= 0.25 * Double(t.unicodeScalars.count) { return false }
        return looksLikeText(text, isWord: isWord)
    }

    /// For when the phone has no word list: a word is a run of letters with
    /// a vowel and a consonant and no letter three times running.
    static func roughWord(_ word: String) -> Bool {
        let letters = Array(word.lowercased().unicodeScalars)
        guard letters.count >= 3 else { return false }
        let vowels = Set("aeiouy".unicodeScalars)
        let hasVowel = letters.contains { vowels.contains($0) }
        let hasConsonant = letters.contains { !vowels.contains($0) }
        var run = 1
        for i in 1..<letters.count {
            run = letters[i] == letters[i - 1] ? run + 1 : 1
            if run >= 3 { return false }
        }
        return hasVowel && hasConsonant
    }
}
