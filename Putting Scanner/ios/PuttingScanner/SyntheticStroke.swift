import Foundation

/// Renders top-down putting footage with known ground truth. Used for the demo and the unit tests.
struct StrokeSpec {
    var fps = 120.0
    var width = 640
    var height = 360
    var pxPerIn = 12.0
    /// Image direction of the target line in degrees (0 = +x, 180 = -x).
    var forwardDeg = 0.0
    var backIn = 7.3
    var followIn = 9.2
    var tBack = 0.40
    var tDown = 0.56
    var faceDeg = 1.1
    var pathDeg = 1.9
    var curvature = 0.004
    var faceRotationDegPerIn = 0.15
    var strikeOffsetIn = 0.0
    var smash = 1.45
    var ballDecel = 6.0
    var noise = 2.0
    var leadInS = 0.30
    var tailS = 0.10
    var impactPhase = 0.37
    var headLenIn = 4.3
    var headWidthIn = 1.5
    var shaftLean = 0.35
    var rightHanded = true
    var seed: UInt64 = 7
    var ballFrac = (x: 0.40, y: 0.50)
}

struct StrokeTruth {
    var impactTimeS: Double
    var backIn: Double
    var followIn: Double
    var tempoBackS: Double
    var tempoDownS: Double
    var faceDeg: Double
    var pathDeg: Double
    var ballDirDeg: Double
    var putterSpeedMph: Double
    var ballSpeedMph: Double
    var strikeOffsetMm: Double
    var pxPerIn: Double
}

private struct SplitMix64 {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func uniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func gaussian() -> Double {
        let u1 = max(uniform(), 1e-12), u2 = uniform()
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}

enum SyntheticStroke {
    private static func coverage(_ sdf: Double) -> Double { min(max(0.5 - sdf, 0), 1) }

    private static func capsuleSDF(x: Double, y: Double, p0: (Double, Double), p1: (Double, Double), r: Double) -> Double {
        let pax = x - p0.0, pay = y - p0.1
        let bax = p1.0 - p0.0, bay = p1.1 - p0.1
        let h = min(max((pax * bax + pay * bay) / (bax * bax + bay * bay), 0), 1)
        return hypot(pax - h * bax, pay - h * bay) - r
    }

    static func render(_ spec: StrokeSpec = StrokeSpec()) -> (frames: [GrayFrame], truth: StrokeTruth) {
        var rng = SplitMix64(state: spec.seed)
        let ppi = spec.pxPerIn
        let th = spec.forwardDeg * .pi / 180
        let U = (x: cos(th), y: sin(th))
        let V = (x: -sin(th), y: cos(th))
        let handed = spec.rightHanded ? 1.0 : -1.0

        let B = spec.backIn, F = spec.followIn
        let tauI = acos(1 - 2 * B / (B + F)) / .pi
        let T = spec.tDown / tauI
        let t0 = spec.leadInS
        let t1 = t0 + spec.tBack
        let tImpactNominal = t1 + spec.tDown
        let t3 = t1 + T
        let dt = 1 / spec.fps
        let offset = spec.impactPhase * dt
        let nFrames = Int(((t3 + spec.tailS + offset) / dt).rounded(.up))

        func sOf(_ t: Double) -> Double {
            if t <= t0 { return 0 }
            if t <= t1 { return -B * (1 - cos(.pi * (t - t0) / spec.tBack)) / 2 }
            if t <= t3 { return -B + (B + F) * (1 - cos(.pi * (t - t1) / T)) / 2 }
            return F
        }

        let rBall = 1.68 / 2
        let fI = spec.faceDeg
        let phi = spec.pathDeg * .pi / 180

        func basis(_ faceDeg: Double) -> (n: (Double, Double), toe: (Double, Double)) {
            let f = faceDeg * .pi / 180
            return ((cos(f), sin(f)), (-handed * sin(f), handed * cos(f)))
        }

        let (nI, toeI) = basis(fI)
        let centroidI = (-spec.strikeOffsetIn * toeI.0 - (rBall + spec.headWidthIn / 2) * nI.0,
                         -spec.strikeOffsetIn * toeI.1 - (rBall + spec.headWidthIn / 2) * nI.1)
        let dPath = (cos(phi), sin(phi))
        let dPerp = (-sin(phi), cos(phi))
        let ballPx = (x: spec.ballFrac.x * Double(spec.width), y: spec.ballFrac.y * Double(spec.height))

        func toPx(_ p: (Double, Double)) -> (Double, Double) {
            (ballPx.x + ppi * (p.0 * U.x + p.1 * V.x), ballPx.y + ppi * (p.0 * U.y + p.1 * V.y))
        }

        let dsdt = (B + F) * .pi / (2 * T) * sin(.pi * tauI)
        let beta = 0.85 * fI + 0.15 * spec.pathDeg
        let bdir = (cos(beta * .pi / 180), sin(beta * .pi / 180))
        let ballSpeed = spec.smash * dsdt
        let tImpact = tImpactNominal

        // Static scene: mat with a gentle texture and alignment markings.
        let w = spec.width, h = spec.height
        var mat = [Double](repeating: 0, count: w * h)
        let lineRows = [Double(h) * 0.28, Double(h) * 0.72]
        for y in 0..<h {
            for x in 0..<w {
                let X = Double(x) + 0.5, Y = Double(y) + 0.5
                var v = 58 + 3 * sin(X / 37) * cos(Y / 53)
                for yy in lineRows {
                    v = max(v, 58 + 130 * coverage(abs(Y - yy) - 1.2))
                }
                let k = ((X - ballPx.x) / (ppi * 2)).rounded()
                if abs(k) <= 20 {
                    let xx = ballPx.x + k * ppi * 2
                    v = max(v, 58 + 120 * coverage(max(abs(X - xx) - 0.8, abs(Y - Double(h) * 0.5) - ppi * 0.9)))
                }
                mat[y * w + x] = v
            }
        }

        let L = spec.headLenIn, W = spec.headWidthIn
        var frames: [GrayFrame] = []
        frames.reserveCapacity(nFrames)
        for i in 0..<nFrames {
            let t = Double(i) * dt - offset
            let s = sOf(t)
            let cUV = (centroidI.0 + s * dPath.0 + 0.5 * spec.curvature * s * s * dPerp.0,
                       centroidI.1 + s * dPath.1 + 0.5 * spec.curvature * s * s * dPerp.1)
            let (nrm, tow) = basis(fI + spec.faceRotationDegPerIn * s)
            let cPx = toPx(cUV)
            var aPx = (ppi * (tow.0 * U.x + tow.1 * V.x), ppi * (tow.0 * U.y + tow.1 * V.y))
            var nPx = (ppi * (nrm.0 * U.x + nrm.1 * V.x), ppi * (nrm.0 * U.y + nrm.1 * V.y))
            let aLen = hypot(aPx.0, aPx.1), nLen = hypot(nPx.0, nPx.1)
            aPx = (aPx.0 / aLen, aPx.1 / aLen)
            nPx = (nPx.0 / nLen, nPx.1 / nLen)
            // Shaft: from the heel end, toward the golfer's side (away from the toe).
            let heelUV = (cUV.0 - (L / 2) * tow.0, cUV.1 - (L / 2) * tow.1)
            var sdir = (-tow.0 * 0.94 - nrm.0 * spec.shaftLean, -tow.1 * 0.94 - nrm.1 * spec.shaftLean)
            let sl = hypot(sdir.0, sdir.1)
            sdir = (sdir.0 / sl, sdir.1 / sl)
            let farUV = (heelUV.0 + 40 * sdir.0, heelUV.1 + 40 * sdir.1)
            let heelPx = toPx(heelUV), farPx = toPx(farUV)
            // Ball position.
            var bUV = (0.0, 0.0)
            if t >= tImpact {
                let tt = t - tImpact
                var dist = ballSpeed * tt - 0.5 * spec.ballDecel * tt * tt
                dist = min(dist, ballSpeed * ballSpeed / (2 * spec.ballDecel))
                bUV = (bdir.0 * dist, bdir.1 * dist)
            }
            let bc = toPx(bUV)

            var frame = GrayFrame(width: w, height: h)
            for y in 0..<h {
                for x in 0..<w {
                    let X = Double(x) + 0.5, Y = Double(y) + 0.5
                    var v = mat[y * w + x]
                    let cs = coverage(capsuleSDF(x: X, y: Y, p0: heelPx, p1: farPx, r: 0.3 * ppi))
                    v = v * (1 - cs) + 18 * cs
                    // Rounded rectangle head.
                    let px = X - cPx.0, py = Y - cPx.1
                    let la = px * aPx.0 + py * aPx.1, ln = px * nPx.0 + py * nPx.1
                    let rc = 0.25 * ppi
                    let qx = abs(la) - (L / 2 * ppi - rc), qy = abs(ln) - (W / 2 * ppi - rc)
                    let hs = hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - rc
                    let ch = coverage(hs)
                    v = v * (1 - ch) + 150 * ch
                    let cb = coverage(hypot(X - bc.0, Y - bc.1) - rBall * ppi)
                    v = v * (1 - cb) + 235 * cb
                    if spec.noise > 0 { v += rng.gaussian() * spec.noise }
                    frame.pixels[y * w + x] = Float(min(max(v, 0), 255))
                }
            }
            frames.append(frame)
        }
        let truth = StrokeTruth(
            impactTimeS: tImpact + offset, backIn: B, followIn: F, tempoBackS: spec.tBack, tempoDownS: spec.tDown,
            faceDeg: fI, pathDeg: spec.pathDeg, ballDirDeg: beta,
            putterSpeedMph: dsdt * inchesPerSecondToMph, ballSpeedMph: ballSpeed * inchesPerSecondToMph,
            strikeOffsetMm: spec.strikeOffsetIn * mmPerInch, pxPerIn: ppi)
        return (frames, truth)
    }
}
