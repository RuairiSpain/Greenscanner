import Foundation

let inchesPerSecondToMph = 3600.0 / 63360.0
let mmPerInch = 25.4
let golfBallDiameterInches = 1.68

/// Settings for one analysis run.
struct AnalysisConfig {
    var fps: Double
    /// Direction of the target line in the image, degrees clockwise from the +x axis (y points down).
    var targetAngleDeg = 0.0
    var ballDiameterIn = golfBallDiameterInches
    /// Ball centre and radius in working-resolution pixels. Overrides detection.
    var ball: (x: Double, y: Double, r: Double)?
    /// Image scale override. Normally derived from the ball size.
    var pxPerIn: Double?
    /// Frame of the mat without the putter. Improves tracking when the putter rests in frame.
    var background: GrayFrame?
    var diffThreshold: Float?
    var minHeadThicknessIn = 0.7
    var rightHanded = true

    init(fps: Double) { self.fps = fps }
}

/// Per-frame signals. Times are seconds relative to impact.
struct StrokeSeries {
    var t: [Double]
    /// Head position along the target line, 0 at impact, positive toward the target (inches).
    var alongIn: [Double]
    /// Head position across the line, positive toward the golfer's right (inches).
    var lateralIn: [Double]
    var speedMph: [Double]
    var alongSpeedMph: [Double]
    /// Face angle against the target line, positive when aimed right.
    var faceDeg: [Double]
    var tracked: [Bool]
    /// Head centre in working-resolution pixels, for the replay overlay.
    var xPx: [Double] = []
    var yPx: [Double] = []
}

/// Metrics for one stroke. Nil means the value could not be measured from this clip.
struct StrokeResult {
    var fps: Double
    var pxPerIn = Double.nan
    var impactTimeS: Double?
    var tempoBackS: Double?
    /// Top of backswing to impact.
    var tempoDownS: Double?
    /// Top of backswing to the end of the follow-through.
    var tempoForwardS: Double?
    var backIn: Double?
    var followIn: Double?
    var faceDeg: Double?
    var pathDeg: Double?
    var ballDirDeg: Double?
    var putterSpeedMph: Double?
    var ballSpeedMph: Double?
    /// Positive toward the toe, negative toward the heel.
    var strikeOffsetMm: Double?
    /// False when the toe/heel side had to be assumed because the shaft was not visible.
    var strikeSideKnown = false
    /// Face angle at the top of the backswing minus the angle at impact.
    var faceRotationTopDeg: Double?
    /// Heuristic 0...1 trust per metric (not a statistical interval).
    var confidence: [String: Double] = [:]
    var series: StrokeSeries?
    var warnings: [String] = []

    /// Backswing time divided by forward-swing time (top to end of follow-through), as PuttMotion shows it.
    var tempoRatio: Double? {
        guard let b = tempoBackS, let f = tempoForwardS, f > 0 else { return nil }
        return b / f
    }

    /// Backswing time divided by downswing time to impact: the 2:1 rhythm ratio coaches talk about.
    var backswingRatio: Double? {
        guard let b = tempoBackS, let d = tempoDownS, d > 0 else { return nil }
        return b / d
    }

    var faceToPathDeg: Double? {
        guard let f = faceDeg, let p = pathDeg else { return nil }
        return f - p
    }

    var smashFactor: Double? {
        guard let b = ballSpeedMph, let p = putterSpeedMph, p > 0 else { return nil }
        return b / p
    }
}

enum Fmt {
    static func value(_ v: Double?, _ unit: String = "", digits: Int = 1, signed: Bool = false) -> String {
        guard let v else { return "–" }
        let s = String(format: signed ? "%+.\(digits)f" : "%.\(digits)f", v)
        return unit.isEmpty ? s : "\(s) \(unit)"
    }
}
