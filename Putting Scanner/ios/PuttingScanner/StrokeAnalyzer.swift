import Foundation

/// Turns a clip of top-down grayscale frames into stroke metrics.
///
/// Coordinate frames: the image has x right and y down. The stroke frame has `u` toward the target and
/// `v` toward the golfer's right, so a positive angle means "to the right of the target line".
enum StrokeAnalyzer {

    // MARK: Local polynomial fit

    /// Least-squares polynomial fit around `tc` using samples within `half` seconds.
    /// Returns the value and first derivative at `tc`, or nil if there are too few samples.
    static func localFit(t: [Double], y: [Double], tc: Double, half: Double, order: Int = 2) -> (value: Double, slope: Double)? {
        var zs: [Double] = [], ys: [Double] = []
        for i in 0..<t.count where y[i].isFinite && abs(t[i] - tc) <= half {
            zs.append((t[i] - tc) / half)
            ys.append(y[i])
        }
        let m = order + 1
        guard zs.count >= m else { return nil }
        // Normal equations A c = b with A[j][k] = sum z^(j+k), b[j] = sum y z^j.
        var A = [[Double]](repeating: [Double](repeating: 0, count: m), count: m)
        var b = [Double](repeating: 0, count: m)
        for (z, yv) in zip(zs, ys) {
            var powers = [Double](repeating: 1, count: 2 * m)
            for p in 1..<(2 * m) { powers[p] = powers[p - 1] * z }
            for j in 0..<m {
                b[j] += yv * powers[j]
                for k in 0..<m { A[j][k] += powers[j + k] }
            }
        }
        guard let c = solve(A, b) else { return nil }
        return (c[0], m > 1 ? c[1] / half : 0)
    }

    /// Gaussian elimination with partial pivoting.
    static func solve(_ matrix: [[Double]], _ rhs: [Double]) -> [Double]? {
        let n = rhs.count
        var a = matrix, b = rhs
        for col in 0..<n {
            var pivot = col
            for r in (col + 1)..<max(n, col + 1) where abs(a[r][col]) > abs(a[pivot][col]) { pivot = r }
            if abs(a[pivot][col]) < 1e-12 { return nil }
            if pivot != col { a.swapAt(pivot, col); b.swapAt(pivot, col) }
            for r in (col + 1)..<max(n, col + 1) {
                let f = a[r][col] / a[col][col]
                if f == 0 { continue }
                for c in col..<n { a[r][c] -= f * a[col][c] }
                b[r] -= f * b[col]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = b[r]
            for c in (r + 1)..<max(n, r + 1) { s -= a[r][c] * x[c] }
            x[r] = s / a[r][r]
        }
        return x
    }

    /// Unwraps angles that are only defined modulo pi, skipping NaNs.
    static func unwrapAxis(_ angles: [Double]) -> [Double] {
        var out = angles
        var prev: Double?
        var offset = 0.0
        for i in 0..<out.count where out[i].isFinite {
            var d = 2 * out[i]
            if let p = prev {
                while d + offset - p > .pi { offset -= 2 * .pi }
                while d + offset - p < -.pi { offset += 2 * .pi }
            }
            let unwrapped = d + offset
            prev = unwrapped
            d = unwrapped
            out[i] = d / 2
        }
        return out
    }

    // MARK: Pipeline

    static func analyze(frames: [GrayFrame], config cfg: AnalysisConfig) -> StrokeResult {
        let n = frames.count
        var result = StrokeResult(fps: cfg.fps)
        guard n >= 8 else {
            result.warnings.append("clip too short to analyse")
            return result
        }
        let times = (0..<n).map { Double($0) / cfg.fps }
        if cfg.fps < 50 {
            result.warnings.append(String(format: "%.0f fps is low; use 120 or 240 fps slow-motion for reliable impact timing", cfg.fps))
        }

        // Ball and scale.
        let pre = Stats.medianFrame(Array(frames.prefix(5)))
        var ballOpt: Ball?
        if let b = cfg.ball {
            var inside: [Float] = [], ring: [Float] = []
            for y in 0..<pre.height {
                for x in 0..<pre.width {
                    let d = hypot(Double(x) - b.x, Double(y) - b.y)
                    if d < 0.6 * b.r { inside.append(pre[x, y]) } else if d > 1.8 * b.r && d < 3 * b.r { ring.append(pre[x, y]) }
                }
            }
            ballOpt = Ball(x: b.x, y: b.y, r: b.r, level: Stats.median(inside),
                           matLevel: ring.isEmpty ? Stats.median(pre.pixels) : Stats.median(ring))
        } else {
            ballOpt = StrokeDetector.detectBall(pre)
        }
        guard let ball = ballOpt else {
            result.warnings.append("could not find the ball; tap it to set its position")
            return result
        }
        let ppi = cfg.pxPerIn ?? (2 * ball.r / cfg.ballDiameterIn)
        result.pxPerIn = ppi

        let bg = cfg.background ?? StrokeDetector.estimateBackground(frames)
        let bgNoBall = StrokeDetector.paintOutBall(bg, ball)

        // Tracking.
        let theta0 = cfg.targetAngleDeg * .pi / 180
        let btrack = StrokeDetector.trackBall(frames: frames, times: times, ball: ball, axisAngleRad: theta0)
        result.warnings += btrack.warnings
        let heads = StrokeDetector.trackHead(frames: frames, background: bgNoBall, ball: ball,
                                             ballPositions: btrack.positions, firstMoved: btrack.firstMoved,
                                             pxPerIn: ppi, diffThreshold: cfg.diffThreshold,
                                             minThicknessIn: cfg.minHeadThicknessIn)
        let found = heads.map { $0 != nil }
        let foundCount = found.filter { $0 }.count
        if foundCount < 6 {
            result.warnings.append("putter head not found; check lighting/contrast or capture a frame without the putter")
            return result
        }
        if Double(foundCount) / Double(n) < 0.5 { result.warnings.append("putter head lost in many frames") }

        let nan = Double.nan
        let cx = heads.map { $0?.cx ?? nan }
        let cy = heads.map { $0?.cy ?? nan }
        let fcx = heads.map { $0?.faceX ?? nan }
        let fcy = heads.map { $0?.faceY ?? nan }
        let axis = unwrapAxis(heads.map { $0?.axisRad ?? nan })

        // Stroke frame. Forward is the side the ball launches toward.
        let u0 = (x: cos(theta0), y: sin(theta0))
        var forwardPositive = true
        if let bv = btrack.velocityPxS {
            forwardPositive = bv.x * u0.x + bv.y * u0.y >= 0
        } else {
            // No launch: the fastest head movement stands in for the forward direction.
            var bestSpeed = 0.0
            for i in 1..<n where cx[i].isFinite && cx[i - 1].isFinite {
                let dt = times[i] - times[i - 1]
                let vx = (cx[i] - cx[i - 1]) / dt, vy = (cy[i] - cy[i - 1]) / dt
                if hypot(vx, vy) > bestSpeed {
                    bestSpeed = hypot(vx, vy)
                    forwardPositive = vx * u0.x + vy * u0.y >= 0
                }
            }
        }
        let th = theta0 + (forwardPositive ? 0 : Double.pi)
        let U = (x: cos(th), y: sin(th))
        let V = (x: -sin(th), y: cos(th))

        // Impact time.
        let halfFrames = cfg.fps >= 90 ? 3.0 : 2.0
        let halfS = (halfFrames + 0.5) / cfg.fps
        let tImpact: Double
        if let ti = btrack.impactTimeS {
            tImpact = ti
        } else {
            var best = (t: times[0], speed: -1.0)
            for t in times {
                if let fx = localFit(t: times, y: cx, tc: t, half: halfS), let fy = localFit(t: times, y: cy, tc: t, half: halfS) {
                    let s = hypot(fx.slope, fy.slope)
                    if s > best.speed { best = (t, s) }
                }
            }
            tImpact = best.t
            result.warnings.append("no ball launch; impact assumed at peak putter speed")
        }
        result.impactTimeS = tImpact

        // Per-frame series from short local fits.
        var along = [Double](repeating: nan, count: n)
        var lateral = along, speed = along, vu = along
        for j in 0..<n where found[j] {
            let t = times[j]
            guard let fx = localFit(t: times, y: cx, tc: t, half: halfS),
                  let fy = localFit(t: times, y: cy, tc: t, half: halfS) else { continue }
            along[j] = fx.value * U.x + fy.value * U.y
            lateral[j] = fx.value * V.x + fy.value * V.y
            speed[j] = hypot(fx.slope, fy.slope) / ppi
            vu[j] = (fx.slope * U.x + fy.slope * U.y) / ppi
        }

        // Direction at impact needs a longer window than speed: the lateral velocity is small, and the
        // centroid of the head outline has a systematic error of about a degree over only a few frames.
        let tTop = transitionTime(times: times, vu: vu, impact: tImpact)
        var pathHalf = 0.2
        if let tTop { pathHalf = min(max(0.8 * (tImpact - tTop), 0.06), 0.2) }
        pathHalf = max(pathHalf, (halfFrames + 0.5) / cfg.fps)
        guard let px = localFit(t: times, y: cx, tc: tImpact, half: pathHalf, order: 3),
              let py = localFit(t: times, y: cy, tc: tImpact, half: pathHalf, order: 3),
              let sx = localFit(t: times, y: cx, tc: tImpact, half: halfS, order: 2),
              let sy = localFit(t: times, y: cy, tc: tImpact, half: halfS, order: 2) else {
            result.warnings.append("putter head not visible around impact")
            return result
        }
        let vDir = (x: px.slope, y: py.slope)
        let pImpact = (x: px.value, y: py.value)
        result.putterSpeedMph = hypot(sx.slope, sy.slope) / ppi * inchesPerSecondToMph
        result.pathDeg = atan2(vDir.x * V.x + vDir.y * V.y, vDir.x * U.x + vDir.y * U.y) * 180 / .pi
        let alongImpact = pImpact.x * U.x + pImpact.y * U.y
        let lateralImpact = pImpact.x * V.x + pImpact.y * V.y
        let alongRel = along.map { ($0 - alongImpact) / ppi }
        let lateralRel = lateral.map { ($0 - lateralImpact) / ppi }

        // Face angle: long axis rotated 90 degrees, signed to point at the target.
        var face = [Double](repeating: nan, count: n)
        for j in 0..<n where found[j] && axis[j].isFinite {
            var nx = -sin(axis[j]), ny = cos(axis[j])
            if nx * U.x + ny * U.y < 0 { nx = -nx; ny = -ny }
            face[j] = atan2(nx * V.x + ny * V.y, nx * U.x + ny * U.y) * 180 / .pi
        }
        // The normal can flip branch across +/-90 degrees; unwrap around the median.
        let finiteFace = face.filter { $0.isFinite }
        let med = Stats.median(finiteFace)
        for j in 0..<n where face[j].isFinite {
            var d = (face[j] - med + 180).truncatingRemainder(dividingBy: 360)
            if d < 0 { d += 360 }
            face[j] = d - 180 + med
        }
        result.faceDeg = localFit(t: times, y: face, tc: tImpact, half: pathHalf, order: 1)?.value
        if let tTop, let fImpact = result.faceDeg,
           let fTop = localFit(t: times, y: face, tc: tTop, half: pathHalf, order: 1)?.value {
            result.faceRotationTopDeg = fTop - fImpact
        }

        // Ball direction and speed.
        if let bv = btrack.velocityPxS {
            result.ballDirDeg = atan2(bv.x * V.x + bv.y * V.y, bv.x * U.x + bv.y * U.y) * 180 / .pi
            result.ballSpeedMph = hypot(bv.x, bv.y) / ppi * inchesPerSecondToMph
        }

        // Strike position along the face.
        if let fx = localFit(t: times, y: fcx, tc: tImpact, half: pathHalf, order: 2),
           let fy = localFit(t: times, y: fcy, tc: tImpact, half: pathHalf, order: 2),
           let ai = localFit(t: times, y: axis, tc: tImpact, half: pathHalf, order: 1) {
            let a = (x: cos(ai.value), y: sin(ai.value))
            var near: [Double] = []
            for j in 0..<n {
                if let sp = heads[j]?.shaftProjection, abs(times[j] - tImpact) <= 4.5 / cfg.fps { near.append(sp) }
            }
            var toe: (x: Double, y: Double)
            if !near.isEmpty {
                // The shaft leaves from the heel, so its projection on the face axis points toward the heel.
                let sign: Double = Stats.median(near) >= 0 ? 1 : -1
                toe = (x: -sign * a.x, y: -sign * a.y)
                result.strikeSideKnown = true
            } else {
                toe = (a.x * V.x + a.y * V.y) >= 0 ? (x: a.x, y: a.y) : (x: -a.x, y: -a.y)
                if !cfg.rightHanded { toe = (x: -toe.x, y: -toe.y) }
                result.warnings.append("shaft not visible; toe/heel side of the strike is assumed")
            }
            let offPx = (ball.x - fx.value) * toe.x + (ball.y - fy.value) * toe.y
            result.strikeOffsetMm = offPx / ppi * mmPerInch
        }

        // Back and follow-through lengths, tempo.
        let ok = alongRel.map { $0.isFinite }
        let preIdx = (0..<n).filter { ok[$0] && times[$0] <= tImpact }
        let postIdx = (0..<n).filter { ok[$0] && times[$0] >= tImpact }
        if preIdx.count >= 3 { result.backIn = max(0, -(preIdx.map { alongRel[$0] }.min() ?? 0)) }
        if postIdx.count >= 3 { result.followIn = max(0, postIdx.map { alongRel[$0] }.max() ?? 0) }
        if let tTop {
            result.tempoDownS = tImpact - tTop
            if let tStart = backswingStart(times: times, vu: vu, top: tTop) {
                result.tempoBackS = tTop - tStart
            } else {
                result.warnings.append("start of the backswing is not visible, tempo is not available")
            }
            if let tEnd = followEnd(times: times, vu: vu, impact: tImpact) {
                result.tempoForwardS = tEnd - tTop
            } else {
                result.warnings.append("the follow-through is not fully visible, forward time is not available")
            }
        } else {
            result.warnings.append("could not find the top of the backswing")
        }
        if let i0 = preIdx.first, let back = result.backIn, back > 1, abs(alongRel[i0]) > 0.8 * back {
            result.warnings.append("putter starts the clip already near the top of the backswing; back length may be short")
        }

        result.series = StrokeSeries(
            t: times.map { $0 - tImpact }, alongIn: alongRel, lateralIn: lateralRel,
            speedMph: speed.map { $0 * inchesPerSecondToMph }, alongSpeedMph: vu.map { $0 * inchesPerSecondToMph },
            faceDeg: face, tracked: found, xPx: cx, yPx: cy)
        result.confidence = confidence(result, fps: cfg.fps, times: times, impact: tImpact, found: found, ball: btrack)
        return result
    }

    /// Heuristic 0...1 trust in each metric, from how much evidence was actually seen
    /// (head frames near impact, ball detections, frame rate). Not a statistical interval.
    static func confidence(_ r: StrokeResult, fps: Double, times: [Double], impact: Double,
                           found: [Bool], ball: BallTrack) -> [String: Double] {
        var nearCount = 0, nearFound = 0
        for i in 0..<times.count where abs(times[i] - impact) <= 0.15 {
            nearCount += 1
            if found[i] { nearFound += 1 }
        }
        let coverage = nearCount > 0 ? Double(nearFound) / Double(nearCount) : 0
        let fpsFactor = min(1, fps / 120)
        let launch = ball.firstMoved != nil
        let ballQ = ball.velocityPxS == nil ? 0 : min(1, Double(ball.fitPoints) / 8) / (1 + ball.fitRmsPx)
        let l = launch ? 1.0 : 0.5
        var c: [String: Double] = [
            "impact_time": min(1, 0.4 + 0.6 * fpsFactor) * (launch ? 1 : 0.4),
            "putter_speed": coverage * (0.6 + 0.4 * fpsFactor) * l,
            "path": coverage * (0.5 + 0.5 * fpsFactor) * l,
            "face": coverage * (0.7 + 0.3 * fpsFactor) * l,
            "ball_dir": ballQ,
            "ball_speed": ballQ * (0.6 + 0.4 * fpsFactor),
            "strike": coverage * (r.strikeSideKnown ? 1 : 0.5) * l,
            "tempo": (r.tempoBackS != nil && r.tempoDownS != nil ? 0.9 : 0) * (0.5 + 0.5 * fpsFactor),
            "tempo_forward": (r.tempoForwardS != nil ? 0.8 : 0) * (0.5 + 0.5 * fpsFactor),
            "length": r.backIn != nil ? coverage : 0,
        ]
        for (k, v) in c { c[k] = min(1, max(0, v)) }
        return c
    }

    /// Last time before impact at which the along-line velocity goes from negative to positive.
    static func transitionTime(times: [Double], vu: [Double], impact: Double) -> Double? {
        var j = times.count - 1
        while j >= 1 {
            if times[j] <= impact + 1e-9, vu[j].isFinite, vu[j - 1].isFinite, vu[j - 1] < 0, vu[j] >= 0 {
                let f = -vu[j - 1] / (vu[j] - vu[j - 1])
                return times[j - 1] + f * (times[j] - times[j - 1])
            }
            j -= 1
        }
        return nil
    }

    /// End of the follow-through: after the forward speed peak, when speed falls below `frac` of that peak.
    /// Nil if the head is still moving at the last tracked frame.
    static func followEnd(times: [Double], vu: [Double], impact: Double, frac: Double = 0.08) -> Double? {
        let idx = (0..<times.count).filter { times[$0] >= impact && vu[$0].isFinite }
        guard idx.count >= 4 else { return nil }
        let sp = idx.map { abs(vu[$0]) }
        guard let peak = sp.max(), let k = sp.firstIndex(of: peak) else { return nil }
        let thr = frac * peak
        var j = k + 1
        while j < idx.count {
            if sp[j] < thr {
                let t0 = times[idx[j - 1]], t1 = times[idx[j]]
                let s0 = sp[j - 1], s1 = sp[j]
                return s0 != s1 ? t0 + (s0 - thr) / (s0 - s1) * (t1 - t0) : t1
            }
            j += 1
        }
        return nil
    }

    /// When the backswing starts: speed first rises above `frac` of its peak, walking back from the top.
    static func backswingStart(times: [Double], vu: [Double], top: Double, frac: Double = 0.08) -> Double? {
        let idx = (0..<times.count).filter { times[$0] <= top && vu[$0].isFinite }
        guard idx.count >= 4 else { return nil }
        let sp = idx.map { abs(vu[$0]) }
        guard let peak = sp.max(), peak > 0 else { return nil }
        let thr = frac * peak
        var j = idx.count - 1
        while j >= 0 && sp[j] < thr { j -= 1 }    // leave the slow region at the top of the backswing
        while j >= 0 && sp[j] >= thr { j -= 1 }   // descend through the backswing
        if j < 0 { return nil }
        let t0 = times[idx[j]], t1 = times[idx[j + 1]]
        let s0 = sp[j], s1 = sp[j + 1]
        return s1 != s0 ? t0 + (thr - s0) / (s1 - s0) * (t1 - t0) : t0
    }
}
