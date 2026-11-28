import Foundation

/// Where a score reaches 100 and where it reaches 0. Defaults are starting points, not tour data.
struct Targets: Codable, Equatable {
    var backswingRatio = 2.0      // backswing : downswing to impact
    var backswingTolerance = 1.0  // |ratio - target| at which the score is 0
    var faceZeroAt = 3.0          // |face| in degrees at which the score is 0
    var pathZeroAt = 4.0
    var faceToPathZeroAt = 3.0
    var strikeZeroAtMm = 15.0
}

struct MetricScore: Equatable {
    var score: Double
    var rating: String
}

enum Scoring {
    static func rating(_ score: Double) -> String {
        if score >= 85 { return "Very good" }
        if score >= 65 { return "Good" }
        if score >= 40 { return "Average" }
        return "Needs work"
    }

    private static func linear(_ error: Double, zeroAt: Double) -> Double {
        max(0, min(100, 100 * (1 - abs(error) / zeroAt)))
    }

    /// Scores for the metrics that were measured, keyed "rhythm", "face", "path", "face_to_path", "strike".
    static func score(_ r: StrokeResult, targets t: Targets = Targets()) -> [String: MetricScore] {
        var raw: [String: Double] = [:]
        if let v = r.backswingRatio { raw["rhythm"] = linear(v - t.backswingRatio, zeroAt: t.backswingTolerance) }
        if let v = r.faceDeg { raw["face"] = linear(v, zeroAt: t.faceZeroAt) }
        if let v = r.pathDeg { raw["path"] = linear(v, zeroAt: t.pathZeroAt) }
        if let v = r.faceToPathDeg { raw["face_to_path"] = linear(v, zeroAt: t.faceToPathZeroAt) }
        if let v = r.strikeOffsetMm { raw["strike"] = linear(v, zeroAt: t.strikeZeroAtMm) }
        return raw.mapValues { MetricScore(score: $0, rating: rating($0)) }
    }
}
