import Foundation
import SwiftUI

enum UnitPreference: String, CaseIterable, Identifiable {
    case imperial, metric
    var id: String { rawValue }
    var label: String { self == .imperial ? "in, mph" : "cm, m/s" }

    func length(_ inches: Double?) -> String {
        guard let inches else { return "–" }
        return self == .imperial ? String(format: "%.1f", inches) : String(format: "%.1f", inches * 2.54)
    }
    var lengthUnit: String { self == .imperial ? "in" : "cm" }

    func speed(_ mph: Double?) -> String {
        guard let mph else { return "–" }
        return self == .imperial ? String(format: "%.1f", mph) : String(format: "%.2f", mph * 0.44704)
    }
    var speedUnit: String { self == .imperial ? "mph" : "m/s" }
}

/// App state: the clip being set up, analysis progress and the latest result.
@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable { case home, loading, setup, analysing, results, failed(String) }

    @Published var phase: Phase = .home
    @Published var clip: VideoClip?
    @Published var config = AnalysisConfig(fps: 120)
    @Published var result: StrokeResult?
    @Published var ballHint: CGPoint?
    @Published var detectedBall: Ball?
    @Published var targetAngleDeg = 0.0
    @Published var rightHanded = true
    /// The putt saved automatically after the last analysis, so it can be marked made or missed.
    @Published var lastPutt: (puttID: UUID, sessionID: UUID)?
    weak var store: SessionStore?
    @AppStorage("units") var units: UnitPreference = .imperial

    func load(url: URL) {
        phase = .loading
        Task {
            do {
                let clip = try await VideoFrameReader.read(url: url)
                setClip(clip)
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func loadDemo() {
        phase = .loading
        Task {
            let rendered = await Task.detached(priority: .userInitiated) { () -> [GrayFrame] in
                var spec = StrokeSpec()
                spec.width = 480; spec.height = 270; spec.pxPerIn = 9
                return SyntheticStroke.render(spec).frames
            }.value
            setClip(VideoClip(frames: rendered, fps: 120))
        }
    }

    private func setClip(_ clip: VideoClip) {
        self.clip = clip
        result = nil
        ballHint = nil
        targetAngleDeg = 0
        detectedBall = StrokeDetector.detectBall(Stats.medianFrame(Array(clip.frames.prefix(5))))
        phase = .setup
    }

    /// The user tapped the ball in the first frame (coordinates in frame pixels).
    func setBallHint(_ point: CGPoint) {
        guard let clip else { return }
        ballHint = point
        let pre = Stats.medianFrame(Array(clip.frames.prefix(5)))
        detectedBall = StrokeDetector.detectBall(pre, hint: (Double(point.x), Double(point.y)))
    }

    func analyse() {
        guard let clip else { return }
        phase = .analysing
        var cfg = AnalysisConfig(fps: clip.fps)
        cfg.targetAngleDeg = targetAngleDeg
        cfg.rightHanded = rightHanded
        if let b = detectedBall { cfg.ball = (b.x, b.y, b.r) }
        let frames = clip.frames
        let config = cfg
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                StrokeAnalyzer.analyze(frames: frames, config: config)
            }.value
            self.result = result
            self.lastPutt = nil
            if result.putterSpeedMph != nil, let store = self.store {
                let putt = Putt(result: result)
                store.add(putt)
                if let session = store.current { self.lastPutt = (putt.id, session.id) }
            }
            self.phase = result.putterSpeedMph == nil ? .failed(result.warnings.joined(separator: "\n")) : .results
        }
    }

    func reset() {
        phase = .home
        clip = nil
        result = nil
        detectedBall = nil
    }

    /// JSON for sharing: every metric plus the per-frame series.
    func exportJSON() -> URL? {
        guard let result else { return nil }
        let data = ResultExport.json(result)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("putting-stroke.json")
        do { try data.write(to: url); return url } catch { return nil }
    }
}

enum ResultExport {
    static func json(_ r: StrokeResult) -> Data {
        func n(_ v: Double?) -> Any {
            if let v, v.isFinite { return v }
            return NSNull()
        }
        var d: [String: Any] = [
            "fps": r.fps, "px_per_in": n(r.pxPerIn), "impact_time_s": n(r.impactTimeS),
            "tempo_back_s": n(r.tempoBackS), "tempo_down_s": n(r.tempoDownS), "back_in": n(r.backIn),
            "follow_in": n(r.followIn), "face_deg": n(r.faceDeg), "path_deg": n(r.pathDeg),
            "face_to_path_deg": n(r.faceToPathDeg), "ball_dir_deg": n(r.ballDirDeg),
            "putter_speed_mph": n(r.putterSpeedMph), "ball_speed_mph": n(r.ballSpeedMph),
            "smash_factor": n(r.smashFactor), "strike_offset_mm": n(r.strikeOffsetMm),
            "strike_side_known": r.strikeSideKnown, "warnings": r.warnings,
        ]
        if let s = r.series {
            func col(_ a: [Double]) -> [Any] { a.map { $0.isFinite ? ($0 as Any) : (NSNull() as Any) } }
            d["series"] = [
                "t_s": col(s.t), "along_in": col(s.alongIn), "lateral_in": col(s.lateralIn),
                "speed_mph": col(s.speedMph), "along_speed_mph": col(s.alongSpeedMph),
                "face_deg": col(s.faceDeg), "tracked": s.tracked,
            ]
        }
        return (try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }
}
