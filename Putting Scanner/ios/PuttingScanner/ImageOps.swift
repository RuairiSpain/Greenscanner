import Foundation

/// Grayscale frame, row-major, brightness 0...255 as Float.
struct GrayFrame {
    let width: Int
    let height: Int
    var pixels: [Float]

    init(width: Int, height: Int, pixels: [Float]) {
        precondition(pixels.count == width * height)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    init(width: Int, height: Int, fill: Float = 0) {
        self.init(width: width, height: height, pixels: [Float](repeating: fill, count: width * height))
    }

    @inline(__always) subscript(x: Int, y: Int) -> Float {
        get { pixels[y * width + x] }
        set { pixels[y * width + x] = newValue }
    }
}

/// Boolean image, one byte per pixel.
struct Mask {
    let width: Int
    let height: Int
    var data: [UInt8]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        data = [UInt8](repeating: 0, count: width * height)
    }

    @inline(__always) subscript(x: Int, y: Int) -> Bool {
        get { data[y * width + x] != 0 }
        set { data[y * width + x] = newValue ? 1 : 0 }
    }

    var count: Int { data.reduce(0) { $0 + Int($1) } }
}

enum ImageOps {
    /// Sum over a k x k window around each pixel (k odd); pixels outside the image count as zero.
    static func windowSum(_ m: Mask, k: Int) -> [Int32] {
        let w = m.width, h = m.height, r = k / 2
        var integral = [Int32](repeating: 0, count: (w + 1) * (h + 1))
        for y in 0..<h {
            var rowSum: Int32 = 0
            for x in 0..<w {
                rowSum += Int32(m.data[y * w + x])
                integral[(y + 1) * (w + 1) + (x + 1)] = integral[y * (w + 1) + (x + 1)] + rowSum
            }
        }
        var out = [Int32](repeating: 0, count: w * h)
        for y in 0..<h {
            let y0 = max(0, y - r), y1 = min(h, y + r + 1)
            for x in 0..<w {
                let x0 = max(0, x - r), x1 = min(w, x + r + 1)
                out[y * w + x] = integral[y1 * (w + 1) + x1] - integral[y0 * (w + 1) + x1]
                    - integral[y1 * (w + 1) + x0] + integral[y0 * (w + 1) + x0]
            }
        }
        return out
    }

    static func erode(_ m: Mask, k: Int) -> Mask {
        let sums = windowSum(m, k: k)
        var out = Mask(width: m.width, height: m.height)
        let full = Int32(k * k)
        for i in 0..<sums.count where sums[i] == full { out.data[i] = 1 }
        return out
    }

    static func dilate(_ m: Mask, k: Int) -> Mask {
        let sums = windowSum(m, k: k)
        var out = Mask(width: m.width, height: m.height)
        for i in 0..<sums.count where sums[i] > 0 { out.data[i] = 1 }
        return out
    }

    static func opening(_ m: Mask, k: Int) -> Mask { dilate(erode(m, k: k), k: k) }
    static func closing(_ m: Mask, k: Int) -> Mask { erode(dilate(m, k: k), k: k) }

    /// Nearest odd integer, at least `minimum`.
    static func odd(_ value: Double, minimum: Int = 3) -> Int {
        var k = Int(value.rounded())
        if k % 2 == 0 { k += 1 }
        return max(k, minimum)
    }

    static func threshold(_ frame: GrayFrame, above level: Float) -> Mask {
        var m = Mask(width: frame.width, height: frame.height)
        for i in 0..<frame.pixels.count where frame.pixels[i] > level { m.data[i] = 1 }
        return m
    }

    /// Pixels where |frame - reference| exceeds `level`.
    static func absDifference(_ frame: GrayFrame, _ reference: GrayFrame, above level: Float) -> Mask {
        var m = Mask(width: frame.width, height: frame.height)
        for i in 0..<frame.pixels.count where abs(frame.pixels[i] - reference.pixels[i]) > level { m.data[i] = 1 }
        return m
    }

    static func diskMask(width: Int, height: Int, cx: Double, cy: Double, radius: Double) -> Mask {
        var m = Mask(width: width, height: height)
        let y0 = max(0, Int(cy - radius) - 1), y1 = min(height, Int(cy + radius) + 2)
        let x0 = max(0, Int(cx - radius) - 1), x1 = min(width, Int(cx + radius) + 2)
        if y0 >= y1 || x0 >= x1 { return m }
        let r2 = radius * radius
        for y in y0..<y1 {
            for x in x0..<x1 {
                let dx = Double(x) - cx, dy = Double(y) - cy
                if dx * dx + dy * dy <= r2 { m.data[y * width + x] = 1 }
            }
        }
        return m
    }

    static func andNot(_ a: inout Mask, _ b: Mask) {
        for i in 0..<a.data.count where b.data[i] != 0 { a.data[i] = 0 }
    }

    static func or(_ a: inout Mask, _ b: Mask) {
        for i in 0..<a.data.count where b.data[i] != 0 { a.data[i] = 1 }
    }
}

/// Connected group of foreground pixels.
struct Blob {
    var xs: [Int]
    var ys: [Int]

    var area: Int { xs.count }
    var cx: Double { Double(xs.reduce(0, +)) / Double(xs.count) }
    var cy: Double { Double(ys.reduce(0, +)) / Double(ys.count) }

    /// Fill ratio of the bounding box and its width/height aspect ratio.
    var fillAndAspect: (fill: Double, aspect: Double) {
        let bw = Double((xs.max() ?? 0) - (xs.min() ?? 0) + 1)
        let bh = Double((ys.max() ?? 0) - (ys.min() ?? 0) + 1)
        return (Double(area) / (bw * bh), bw / bh)
    }

    /// Covariance (xx, xy, yy).
    var covariance: (xx: Double, xy: Double, yy: Double) {
        guard area > 2 else { return (1, 0, 1) }
        let mx = cx, my = cy
        var sxx = 0.0, sxy = 0.0, syy = 0.0
        for i in 0..<xs.count {
            let dx = Double(xs[i]) - mx, dy = Double(ys[i]) - my
            sxx += dx * dx; sxy += dx * dy; syy += dy * dy
        }
        let n = Double(area - 1)
        return (sxx / n, sxy / n, syy / n)
    }

    /// sqrt of the ratio between the largest and smallest covariance eigenvalues.
    var isotropyRatio: Double {
        let c = covariance
        let (l1, l2) = Blob.eigenvalues(c.xx, c.xy, c.yy)
        return (l1 / max(l2, 1e-9)).squareRoot()
    }

    static func eigenvalues(_ xx: Double, _ xy: Double, _ yy: Double) -> (Double, Double) {
        let mean = 0.5 * (xx + yy)
        let diff = (0.25 * (xx - yy) * (xx - yy) + xy * xy).squareRoot()
        return (mean + diff, max(mean - diff, 0))
    }

    /// Long-axis angle in [0, pi) and elongation. Second moments for elongated blobs, otherwise the
    /// minimum-area bounding rectangle (stable for squarish mallet heads).
    func longAxis() -> (angle: Double, elongation: Double) {
        let c = covariance
        let (l1, l2) = Blob.eigenvalues(c.xx, c.xy, c.yy)
        let ratio = (l1 / max(l2, 1e-9)).squareRoot()
        if ratio > 1.4 {
            var ang = 0.5 * atan2(2 * c.xy, c.xx - c.yy)
            ang = ang.truncatingRemainder(dividingBy: .pi)
            if ang < 0 { ang += .pi }
            return (ang, ratio)
        }
        let mx = cx, my = cy
        let px = xs.map { Double($0) - mx }, py = ys.map { Double($0) - my }
        var bestArea = Double.infinity, bestAngle = 0.0, bestW1 = 0.0, bestW2 = 0.0
        for deg in stride(from: 0.0, to: 90.0, by: 1.0) {
            let a = deg * .pi / 180
            let ca = cos(a), sa = sin(a)
            var min1 = Double.infinity, max1 = -Double.infinity, min2 = Double.infinity, max2 = -Double.infinity
            for i in 0..<px.count {
                let p1 = px[i] * ca + py[i] * sa
                let p2 = -px[i] * sa + py[i] * ca
                min1 = min(min1, p1); max1 = max(max1, p1)
                min2 = min(min2, p2); max2 = max(max2, p2)
            }
            let w1 = max1 - min1, w2 = max2 - min2
            if w1 * w2 < bestArea { bestArea = w1 * w2; bestAngle = a; bestW1 = w1; bestW2 = w2 }
        }
        var ang = bestW1 >= bestW2 ? bestAngle : bestAngle + .pi / 2
        ang = ang.truncatingRemainder(dividingBy: .pi)
        if ang < 0 { ang += .pi }
        return (ang, ratio)
    }

    /// 8-connected components of a mask, discarding those smaller than `minArea`.
    static func label(_ mask: Mask, minArea: Int = 1) -> [Blob] {
        let w = mask.width, h = mask.height
        var visited = [Bool](repeating: false, count: w * h)
        var blobs: [Blob] = []
        var stack: [Int] = []
        for start in 0..<(w * h) where mask.data[start] != 0 && !visited[start] {
            visited[start] = true
            stack.removeAll(keepingCapacity: true)
            stack.append(start)
            var xs: [Int] = [], ys: [Int] = []
            while let p = stack.popLast() {
                let y = p / w, x = p % w
                xs.append(x); ys.append(y)
                for dy in -1...1 {
                    let ny = y + dy
                    if ny < 0 || ny >= h { continue }
                    for dx in -1...1 {
                        if dx == 0 && dy == 0 { continue }
                        let nx = x + dx
                        if nx < 0 || nx >= w { continue }
                        let q = ny * w + nx
                        if mask.data[q] != 0 && !visited[q] {
                            visited[q] = true
                            stack.append(q)
                        }
                    }
                }
            }
            if xs.count >= minArea { blobs.append(Blob(xs: xs, ys: ys)) }
        }
        return blobs
    }
}

enum Stats {
    static func median(_ values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        let n = s.count
        return n % 2 == 1 ? s[n / 2] : 0.5 * (s[n / 2 - 1] + s[n / 2])
    }

    static func percentile(_ values: [Float], _ p: Double) -> Float {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        let pos = p / 100 * Double(s.count - 1)
        let lo = Int(pos.rounded(.down)), hi = min(lo + 1, s.count - 1)
        let f = Float(pos - Double(lo))
        return s[lo] * (1 - f) + s[hi] * f
    }

    static func median(_ values: [Double]) -> Double {
        Double(median(values.map { Float($0) }))
    }

    /// Per-pixel median of several frames.
    static func medianFrame(_ frames: [GrayFrame]) -> GrayFrame {
        let first = frames[0]
        var out = GrayFrame(width: first.width, height: first.height)
        var column = [Float](repeating: 0, count: frames.count)
        for i in 0..<first.pixels.count {
            for (j, f) in frames.enumerated() { column[j] = f.pixels[i] }
            out.pixels[i] = median(column)
        }
        return out
    }
}
