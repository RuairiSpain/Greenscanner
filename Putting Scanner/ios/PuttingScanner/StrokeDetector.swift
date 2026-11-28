import Foundation

struct Ball {
    var x: Double
    var y: Double
    var r: Double
    /// Brightness of the ball.
    var level: Float
    /// Brightness of the mat around it.
    var matLevel: Float
}

struct BallTrack {
    var positions: [(x: Double, y: Double)?]
    var firstMoved: Int?
    var impactTimeS: Double?
    /// Image axes, pixels per second.
    var velocityPxS: (x: Double, y: Double)?
    /// Detections used in the launch fit and their scatter around the fitted line.
    var fitPoints = 0
    var fitRmsPx = 0.0
    var warnings: [String] = []
}

struct HeadObservation {
    var cx: Double
    var cy: Double
    /// Long axis of the head in [0, pi).
    var axisRad: Double
    var elongation: Double
    /// Centre of the head along its long axis, i.e. the middle of the face.
    var faceX: Double
    var faceY: Double
    /// Shaft direction projected on the long axis. Its sign points to the heel.
    var shaftProjection: Double?
    var area: Int
}

enum StrokeDetector {
    static func estimateBackground(_ frames: [GrayFrame], samples: Int = 48) -> GrayFrame {
        let count = min(samples, frames.count)
        var picks: [GrayFrame] = []
        var last = -1
        for i in 0..<count {
            let idx = count == 1 ? 0 : Int((Double(i) * Double(frames.count - 1) / Double(count - 1)).rounded(.down))
            if idx != last { picks.append(frames[idx]); last = idx }
        }
        return Stats.medianFrame(picks)
    }

    /// Lower is rounder. Nil if the blob is clearly not a disk.
    private static func ballLikeness(_ blob: Blob) -> Double? {
        guard blob.area >= 12 else { return nil }
        let (fill, aspect) = blob.fillAndAspect
        let iso = blob.isotropyRatio
        guard fill >= 0.62, fill <= 0.92, aspect >= 0.7, aspect <= 1.43, iso < 1.35 else { return nil }
        return abs(fill - 0.785) + abs(aspect - 1) + (iso - 1)
    }

    /// Finds the resting ball: the brightest compact, round blob.
    /// `hint` restricts the search to blobs within 40 pixels of a point the user tapped.
    static func detectBall(_ img: GrayFrame, hint: (x: Double, y: Double)? = nil) -> Ball? {
        let mat = Stats.median(img.pixels)
        let hi = Stats.percentile(img.pixels, 99.95)
        if hi - mat < 25 { return nil }
        var best: (score: Double, blob: Blob)?
        // Brightest level first, so a ball touching a similarly bright head is still isolated.
        for frac in [Float(0.8), 0.65, 0.5] {
            let thr = mat + frac * (hi - mat)
            for blob in Blob.label(ImageOps.threshold(img, above: thr), minArea: 12) {
                guard let s = ballLikeness(blob) else { continue }
                if let hint, hypot(blob.cx - hint.x, blob.cy - hint.y) > 40 { continue }
                if best == nil || s - 1e-4 * Double(blob.area) < best!.score - 1e-4 * Double(best!.blob.area) {
                    best = (s, blob)
                }
            }
            if best != nil { break }
        }
        guard var blob = best?.blob else { return nil }
        var r0 = (Double(blob.area) / .pi).squareRoot()
        var cx = blob.cx, cy = blob.cy
        // Refine: brightness of the disk and of a ring around it give a threshold between ball and mat.
        var inside: [Float] = [], ring: [Float] = []
        for y in 0..<img.height {
            for x in 0..<img.width {
                let d = hypot(Double(x) - cx, Double(y) - cy)
                if d < 0.6 * r0 { inside.append(img[x, y]) }
                else if d > 1.8 * r0 && d < 3.0 * r0 { ring.append(img[x, y]) }
            }
        }
        let ballLevel = Stats.median(inside)
        let matLocal = ring.isEmpty ? mat : Stats.median(ring)
        let thr = matLocal + 0.65 * (ballLevel - matLocal)
        var near = Mask(width: img.width, height: img.height)
        for y in 0..<img.height {
            for x in 0..<img.width where img[x, y] > thr && hypot(Double(x) - cx, Double(y) - cy) < 2.0 * r0 {
                near[x, y] = true
            }
        }
        let refined = Blob.label(near, minArea: 12).filter { hypot($0.cx - cx, $0.cy - cy) < r0 }
        if let b = refined.max(by: { $0.area < $1.area }) {
            blob = b
            cx = b.cx; cy = b.cy
            r0 = (Double(b.area) / .pi).squareRoot()
        }
        return Ball(x: cx, y: cy, r: r0, level: ballLevel, matLevel: matLocal)
    }

    /// Replaces the ball in the background image with the surrounding mat level.
    static func paintOutBall(_ bg: GrayFrame, _ ball: Ball) -> GrayFrame {
        var out = bg
        let disk = ImageOps.diskMask(width: bg.width, height: bg.height, cx: ball.x, cy: ball.y, radius: 1.5 * ball.r)
        for i in 0..<disk.data.count where disk.data[i] != 0 { out.pixels[i] = ball.matLevel }
        return out
    }

    /// Follows the ball from its rest position and fits its launch.
    static func trackBall(frames: [GrayFrame], times: [Double], ball: Ball, axisAngleRad: Double) -> BallTrack {
        let n = frames.count
        var positions = [(x: Double, y: Double)?](repeating: nil, count: n)
        var warnings: [String] = []
        // Absolute brightness test: the ball stays a full disk when it rolls over white mat markings, and the
        // opening removes thin markings. A threshold near the ball level rejects a duller putter head.
        let thr = ball.matLevel + 0.7 * (ball.level - ball.matLevel)
        let area0 = Double.pi * ball.r * ball.r
        let rest = (x: ball.x, y: ball.y)
        let axis = (x: cos(axisAngleRad), y: sin(axisAngleRad))
        let kOpen = ImageOps.odd(0.4 * 2 * ball.r, minimum: 3)
        var movedAt: Int?
        var prev: (x: Double, y: Double)?
        var prevT = 0.0
        var vel = (x: 0.0, y: 0.0)
        for i in 0..<n {
            let m = ImageOps.opening(ImageOps.threshold(frames[i], above: thr), k: kOpen)
            var cands: [(x: Double, y: Double)] = []
            for b in Blob.label(m, minArea: Int(0.4 * area0)) {
                if Double(b.area) > 1.7 * area0 { continue }
                let (fill, aspect) = b.fillAndAspect
                if fill < 0.6 || aspect < 0.6 || aspect > 1.65 { continue }
                cands.append((b.cx, b.cy))
            }
            if movedAt == nil {
                var best: (dist: Double, c: (x: Double, y: Double))?
                var atRest = false
                for c in cands {
                    let dx = c.x - rest.x, dy = c.y - rest.y
                    let dist = hypot(dx, dy)
                    if dist < 0.2 * ball.r {
                        positions[i] = c
                        atRest = true
                        break
                    }
                    let along = abs((dx * axis.x + dy * axis.y) / max(dist, 1e-9))
                    if dist > 0.25 * ball.r && along > cos(40 * Double.pi / 180) {
                        if best == nil || dist < best!.dist { best = (dist, c) }
                    }
                }
                if !atRest, let b = best {
                    movedAt = i
                    positions[i] = b.c
                    prev = b.c
                    prevT = times[i]
                }
            } else if let p = prev {
                let dt = times[i] - prevT
                let pred = (x: p.x + vel.x * dt, y: p.y + vel.y * dt)
                let gate = max(3.0 * ball.r, 1.5 * hypot(vel.x, vel.y) * dt)
                var best: (dist: Double, c: (x: Double, y: Double))?
                for c in cands {
                    let dist = hypot(c.x - pred.x, c.y - pred.y)
                    if dist < gate && (best == nil || dist < best!.dist) { best = (dist, c) }
                }
                if let b = best {
                    positions[i] = b.c
                    if i > movedAt! {
                        let d = max(dt, 1e-6)
                        vel = ((b.c.x - p.x) / d, (b.c.y - p.y) / d)
                    }
                    prev = b.c
                    prevT = times[i]
                }
            }
        }
        var track = BallTrack(positions: positions, firstMoved: movedAt)
        guard let k0 = movedAt else {
            warnings.append("ball launch not detected; impact timing and ball metrics unavailable")
            track.warnings = warnings
            return track
        }
        // Launch fit over the first detections after the ball starts moving.
        var pts: [(i: Int, p: (x: Double, y: Double))] = []
        for i in k0..<n {
            if let p = positions[i], times[i] - times[k0] <= 0.12 { pts.append((i, p)) }
            if pts.count >= 30 { break }
        }
        if pts.count < 3 {
            warnings.append("ball seen in fewer than 3 frames after launch; ball speed and direction are approximate")
            pts = []
            for i in k0..<n {
                if let p = positions[i] { pts.append((i, p)) }
                if pts.count >= 3 { break }
            }
        }
        if pts.count >= 2 {
            let t = pts.map { times[$0.i] }
            let tMean = t.reduce(0, +) / Double(t.count)
            let xMean = pts.map { $0.p.x }.reduce(0, +) / Double(pts.count)
            let yMean = pts.map { $0.p.y }.reduce(0, +) / Double(pts.count)
            var denom = 0.0, sx = 0.0, sy = 0.0
            for j in 0..<pts.count {
                let tc = t[j] - tMean
                denom += tc * tc
                sx += tc * (pts[j].p.x - xMean)
                sy += tc * (pts[j].p.y - yMean)
            }
            if denom > 0 {
                let v = (x: sx / denom, y: sy / denom)
                track.velocityPxS = v
                track.fitPoints = pts.count
                var sq = 0.0
                for j in 0..<pts.count {
                    let tc = t[j] - tMean
                    let ex = pts[j].p.x - (xMean + tc * v.x), ey = pts[j].p.y - (yMean + tc * v.y)
                    sq += ex * ex + ey * ey
                }
                track.fitRmsPx = (sq / Double(pts.count)).squareRoot()
                let speed = hypot(v.x, v.y)
                if speed > 1e-6 {
                    // Distance travelled along the fitted line vs time; its zero crossing is the impact time.
                    let u = (x: v.x / speed, y: v.y / speed)
                    let s = pts.map { ($0.p.x - rest.x) * u.x + ($0.p.y - rest.y) * u.y }
                    let sMean = s.reduce(0, +) / Double(s.count)
                    var num = 0.0
                    for j in 0..<s.count { num += (t[j] - tMean) * (s[j] - sMean) }
                    let slope = num / denom
                    if slope > 0 {
                        let intercept = sMean - slope * tMean
                        track.impactTimeS = -intercept / slope
                    }
                }
            }
        }
        if track.impactTimeS == nil {
            var gaps: [Double] = []
            for i in 1..<times.count { gaps.append(times[i] - times[i - 1]) }
            track.impactTimeS = times[k0] - 0.5 * Stats.median(gaps)
            warnings.append("impact time estimated to within one frame")
        }
        track.warnings = warnings
        return track
    }

    /// Finds the putter head in each frame and measures its centre, orientation and face centre.
    static func trackHead(frames: [GrayFrame], background: GrayFrame, ball: Ball,
                          ballPositions: [(x: Double, y: Double)?], firstMoved: Int?,
                          pxPerIn: Double, diffThreshold: Float?, minThicknessIn: Double) -> [HeadObservation?] {
        let n = frames.count, w = frames[0].width, h = frames[0].height
        // Noise level from the difference to the background, sampled sparsely.
        var samples: [Float] = []
        let stride = max(1, n / 12)
        for fi in Swift.stride(from: 0, to: n, by: stride) {
            let f = frames[fi]
            for p in Swift.stride(from: 0, to: f.pixels.count, by: 97) {
                samples.append(abs(f.pixels[p] - background.pixels[p]))
            }
        }
        let sigma = 1.4826 * Stats.median(samples)
        let thr = diffThreshold ?? max(10, 6 * sigma)
        let k = ImageOps.odd(minThicknessIn * pxPerIn, minimum: 3)
        let margin = 1.5   // pixels beyond the ball edge that are cut from the head mask
        let minArea = max(30, Int(0.8 * Double.pi * ball.r * ball.r))
        var out = [HeadObservation?](repeating: nil, count: n)
        var prev: HeadObservation?
        for i in 0..<n {
            // Closing first: where the head passes over markings of similar brightness, small holes would
            // otherwise make the opening shred the outline.
            let fg = ImageOps.closing(ImageOps.absDifference(frames[i], background, above: thr), k: 5)
            var core = ImageOps.opening(fg, k: k)
            // Before launch the ball sits at its rest spot; afterwards only its current position is excluded,
            // so the follow-through can pass over the place where the ball used to be.
            var removed = Mask(width: w, height: h)
            if firstMoved == nil || i < firstMoved! {
                removed = ImageOps.diskMask(width: w, height: h, cx: ball.x, cy: ball.y, radius: ball.r + margin)
            }
            let bp = ballPositions[i]
            if let bp {
                ImageOps.or(&removed, ImageOps.diskMask(width: w, height: h, cx: bp.x, cy: bp.y, radius: ball.r + margin))
            }
            ImageOps.andNot(&core, removed)
            let blobs = Blob.label(core, minArea: minArea)
            guard var blob = blobs.max(by: { $0.area < $1.area }) else { continue }
            if let prev {
                let big = blobs.filter { Double($0.area) >= 0.7 * Double(blob.area) }
                blob = big.min(by: { hypot($0.cx - prev.cx, $0.cy - prev.cy) < hypot($1.cx - prev.cx, $1.cy - prev.cy) }) ?? blob
            }
            let (ang, elong) = blob.longAxis()
            let ax = cos(ang), ay = sin(ang)
            let cen = (x: blob.cx, y: blob.cy)
            let proj = zip(blob.xs, blob.ys).map { (Double($0) - cen.x) * ax + (Double($1) - cen.y) * ay }.sorted()
            func pct(_ p: Double) -> Double {
                let pos = p / 100 * Double(proj.count - 1)
                let lo = Int(pos.rounded(.down)), hi = min(lo + 1, proj.count - 1)
                return proj[lo] * (1 - (pos - Double(lo))) + proj[hi] * (pos - Double(lo))
            }
            let mid = 0.5 * (pct(2) + pct(98))
            let face = (x: cen.x + mid * ax, y: cen.y + mid * ay)
            // Shaft: foreground outside the dilated head and away from the ball.
            var ring = fg
            ImageOps.andNot(&ring, ImageOps.dilate(core, k: k + 4))
            ImageOps.andNot(&ring, ImageOps.diskMask(width: w, height: h, cx: ball.x, cy: ball.y, radius: 1.6 * ball.r))
            if let bp {
                ImageOps.andNot(&ring, ImageOps.diskMask(width: w, height: h, cx: bp.x, cy: bp.y, radius: 1.8 * ball.r))
            }
            var shaftProj: Double?
            let y0 = max(0, Int(cen.y - 9 * pxPerIn)), y1 = min(h, Int(cen.y + 9 * pxPerIn) + 1)
            let x0 = max(0, Int(cen.x - 9 * pxPerIn)), x1 = min(w, Int(cen.x + 9 * pxPerIn) + 1)
            var sxSum = 0.0, sySum = 0.0, sCount = 0
            if y0 < y1 && x0 < x1 {
                for y in y0..<y1 {
                    for x in x0..<x1 where ring.data[y * w + x] != 0 {
                        sxSum += Double(x); sySum += Double(y); sCount += 1
                    }
                }
            }
            if sCount > 12 {
                let vx = sxSum / Double(sCount) - cen.x, vy = sySum / Double(sCount) - cen.y
                if hypot(vx, vy) > 1.5 * pxPerIn { shaftProj = vx * ax + vy * ay }
            }
            let obs = HeadObservation(cx: cen.x, cy: cen.y, axisRad: ang, elongation: elong,
                                      faceX: face.x, faceY: face.y, shaftProjection: shaftProj, area: blob.area)
            out[i] = obs
            prev = obs
        }
        return out
    }
}
