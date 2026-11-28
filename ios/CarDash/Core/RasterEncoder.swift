import Foundation

/// Encodes an AMap bitmap into the CarDash raster wire format (see raster.h).
/// Three encodings back the 12 styles:
///   - material grid (kind 0): 4-bit 0 block / 1 road / 2 park / 3 water,
///     shared by styles 1,2,3,4,6,7,8,9 — the board picks palette + effects.
///   - road mask (kind 1): 0/1, used by style 5 (minimal black & white).
///   - indexed 16-colour (kind 2): packed palette, used by styles 0 & 10.
/// All are run-length encoded, hex-escaped and split into D lines so every BLE
/// write stays ASCII-safe and inside the board's 512-byte line buffer.
enum RasterEncoder {

    // MARK: - pixel helpers

    private static func rgb(_ v: UInt32) -> (Int, Int, Int) {
        (Int((v >> 16) & 255), Int((v >> 8) & 255), Int(v & 255))
    }

    private static func hsv(_ r: Int, _ g: Int, _ b: Int) -> (h: Double, s: Double, v: Double) {
        let rf = Double(r) / 255, gf = Double(g) / 255, bf = Double(b) / 255
        let mx = max(rf, gf, bf), mn = min(rf, gf, bf), d = mx - mn
        var h: Double = 0
        if d > 0.0001 {
            if mx == rf { h = 60 * ((gf - bf) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == gf { h = 60 * ((bf - rf) / d + 2) }
            else { h = 60 * ((rf - gf) / d + 4) }
            if h < 0 { h += 360 }
        }
        let s = mx > 0 ? d / mx : 0
        return (h, s, mx)
    }

    // MARK: - material classification (kind 0)

    /// HSV-thresholded 4-class material map. Mirrors the reference project's
    /// approach: water = high-sat blue, park = green, road = white or orange,
    /// everything else (labels, buildings, icons) = block. A 3x3 majority pass
    /// removes speckle so the board's palette swap reads cleanly.
    static func classify(_ px: [UInt32], side: Int) -> [UInt8] {
        var cls = [UInt8](repeating: 0, count: px.count)
        for i in 0..<px.count {
            let (r, g, b) = rgb(px[i])
            let (h, s, v) = hsv(r, g, b)
            var c: UInt8 = 0                       // block
            if s > 0.12 && h >= 180 && h < 255 { c = 3 }        // water (blue/cyan)
            else if s > 0.10 && h >= 60 && h < 170 { c = 2 }    // park (green)
            else if s > 0.18 && h >= 10 && h < 60 && v > 0.45 { c = 1 }  // orange trunk road
            else if v >= 0.97 && s < 0.12 { c = 1 }             // white road
            cls[i] = c
        }
        return majority3(cls, side: side, values: 4)
    }

    // MARK: - minimal road mask (kind 1)

    static func roadMask(_ px: [UInt32], side: Int) -> [UInt8] {
        var m = [UInt8](repeating: 0, count: px.count)
        for i in 0..<px.count {
            let (r, g, b) = rgb(px[i])
            let white = r >= 250 && g >= 250 && b >= 250
            let orange = r >= 200 && g >= 125 && g <= 245 && b + 25 < g && r >= g && (r - b) >= 45
            m[i] = (white || orange) ? 1 : 0
        }
        return majority3(m, side: side, values: 2)
    }

    // MARK: - indexed 16-colour (kind 2)

    /// Frequency-ranked 16-colour quantisation with a weighted-RGB nearest
    /// lookup. The palette is emitted as 16 RGB565 colours in the P line.
    static func quantize16(_ px: [UInt32]) -> (indices: [UInt8], paletteHex: String) {
        var counts: [UInt32: Int] = [:]
        for v in px { counts[v, default: 0] += 1 }
        let ranked = counts.keys.sorted { counts[$0]! > counts[$1]! }
        let pal = Array(ranked.prefix(16))
        var lookup: [UInt32: UInt8] = [:]
        for c in counts.keys {
            var best = 0, bestD = Int.max
            for (i, p) in pal.enumerated() {
                let d = dist565(c, p)
                if d < bestD { bestD = d; best = i }
            }
            lookup[c] = UInt8(best)
        }
        var idx = [UInt8](repeating: 0, count: px.count)
        for (i, v) in px.enumerated() { idx[i] = lookup[v] ?? 0 }
        var hex = ""
        for p in pal {
            let r5 = (p >> 19) & 31, g6 = (p >> 10) & 63, b5 = (p >> 3) & 31
            let rgb565 = (r5 << 11) | (g6 << 5) | b5
            hex += String(format: "%06x", rgb565)
        }
        return (idx, hex)
    }

    private static func dist565(_ a: UInt32, _ b: UInt32) -> Int {
        let ar = (a >> 16) & 255, ag = (a >> 8) & 255, ab = a & 255
        let br = (b >> 16) & 255, bg = (b >> 8) & 255, bb = b & 255
        let dr = Int(ar) - Int(br), dg = Int(ag) - Int(bg), db = Int(ab) - Int(bb)
        return dr * dr * 4 + dg * dg * 8 + db * db * 4
    }

    // MARK: - noise cleanup

    private static func majority3(_ src: [UInt8], side: Int, values: Int) -> [UInt8] {
        var out = src
        for y in 1..<(side - 1) {
            for x in 1..<(side - 1) {
                let i = y * side + x
                var votes = [Int](repeating: 0, count: values)
                for dy in -1...1 {
                    for dx in -1...1 {
                        let v = Int(src[(y + dy) * side + (x + dx)])
                        if v < values { votes[v] += 1 }
                    }
                }
                var best = 0, bestN = -1
                for (v, n) in votes.enumerated() where n > bestN { best = v; bestN = n }
                out[i] = UInt8(best)
            }
        }
        return out
    }

    // MARK: - RLE + hex + framing

    /// RLE: each byte = (run-1)<<4 | index, max run 16. Then hex-escaped.
    private static func rleHex(_ idx: [UInt8]) -> String {
        var bytes = [UInt8]()
        var i = 0
        while i < idx.count {
            let v = idx[i] & 15
            var run = 1
            while i + run < idx.count && run < 16 && (idx[i + run] & 15) == v { run += 1 }
            bytes.append(UInt8(((run - 1) << 4) | Int(v)))
            i += run
        }
        var s = ""
        s.reserveCapacity(bytes.count * 2)
        for b in bytes { s += String(format: "%02x", b) }
        return s
    }

    /// Build the complete G[/P]D... line list for one frame.
    /// - parameters:
    ///   - frame: monotonic frame id
    ///   - kind: 0 material / 1 mask / 2 indexed
    ///   - indices: the 4-bit values (already clamped to 0..15)
    ///   - side: grid edge
    ///   - mmpp: millimetres per pixel
    ///   - paletteHex: 16 RGB565 colours (only for kind 2)
    ///   - maxHexPerLine: hex chars per D line (kept < ~440 for the 512-byte board buffer)
    static func lines(frame: UInt32, kind: Int, indices: [UInt8], side: Int,
                      mmpp: Int, paletteHex: String?, maxHexPerLine: Int = 420) -> [String] {
        var out: [String] = []
        let hasPal = (kind == 2 && paletteHex != nil) ? 1 : 0
        out.append("G,\(frame),\(kind),\(side),\(side),\(mmpp),\(hasPal)")
        if hasPal == 1, let p = paletteHex { out.append("P,\(frame),\(p)") }
        let hex = rleHex(indices)
        let total = max(1, (hex.count + maxHexPerLine - 1) / maxHexPerLine)
        var off = 0, seq = 1
        while off < hex.count {
            let end = min(off + maxHexPerLine, hex.count)
            let chunk = String(hex[hex.index(hex.startIndex, offsetBy: off)..<hex.index(hex.startIndex, offsetBy: end)])
            out.append("D,\(frame),\(seq),\(total),\(chunk)")
            seq += 1
            off = end
        }
        return out
    }

    /// Metres-per-pixel at a given zoom/latitude, from the Web-Mercator formula.
    static func mmpp(lat: Double, zoom: Int) -> Int {
        let latRad = lat * .pi / 180
        let m = 156543.03392 * cos(latRad) / pow(2, Double(zoom))
        return Int(m * 1000)
    }
}
