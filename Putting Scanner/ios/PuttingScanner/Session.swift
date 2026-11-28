import Foundation

/// Metrics saved for one putt.
struct Putt: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var made: Bool?
    var distanceFt: Double?
    var tag: String?
    var faceDeg: Double?
    var pathDeg: Double?
    var faceToPathDeg: Double?
    var ballDirDeg: Double?
    var putterSpeedMph: Double?
    var ballSpeedMph: Double?
    var tempoRatio: Double?
    var backswingRatio: Double?
    var backIn: Double?
    var followIn: Double?
    var strikeOffsetMm: Double?
    var faceRotationTopDeg: Double?

    init(result r: StrokeResult, made: Bool? = nil, distanceFt: Double? = nil, tag: String? = nil) {
        self.made = made; self.distanceFt = distanceFt; self.tag = tag
        faceDeg = r.faceDeg; pathDeg = r.pathDeg; faceToPathDeg = r.faceToPathDeg
        ballDirDeg = r.ballDirDeg; putterSpeedMph = r.putterSpeedMph; ballSpeedMph = r.ballSpeedMph
        tempoRatio = r.tempoRatio; backswingRatio = r.backswingRatio; backIn = r.backIn; followIn = r.followIn
        strikeOffsetMm = r.strikeOffsetMm; faceRotationTopDeg = r.faceRotationTopDeg
    }
}

/// Mean, spread and trend of one metric across a session.
struct MetricStats: Equatable {
    var n: Int
    var mean: Double
    var std: Double
    var min: Double
    var max: Double
    /// Least-squares change per putt; nil with fewer than three putts.
    var trendPerPutt: Double?
}

struct DistanceBand: Equatable {
    var label: String
    var made: Int
    var putts: Int
}

struct Session: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var date = Date()
    var putts: [Putt] = []

    /// Metric name -> accessor, in display order.
    static let metrics: [(key: String, title: String, unit: String, value: (Putt) -> Double?)] = [
        ("face", "Face angle", "°", { $0.faceDeg }),
        ("path", "Path", "°", { $0.pathDeg }),
        ("face_to_path", "Face to path", "°", { $0.faceToPathDeg }),
        ("ball_dir", "Ball direction", "°", { $0.ballDirDeg }),
        ("putter_speed", "Putter speed", "mph", { $0.putterSpeedMph }),
        ("ball_speed", "Ball speed", "mph", { $0.ballSpeedMph }),
        ("backswing_ratio", "Backswing : down", ":1", { $0.backswingRatio }),
        ("tempo", "Tempo (back ÷ forward)", "", { $0.tempoRatio }),
        ("back", "Backswing", "in", { $0.backIn }),
        ("follow", "Follow-through", "in", { $0.followIn }),
        ("strike", "Strike (+ toe)", "mm", { $0.strikeOffsetMm }),
        ("rotation_top", "Face rotation at top", "°", { $0.faceRotationTopDeg }),
    ]

    func values(_ accessor: (Putt) -> Double?) -> [Double] { putts.compactMap(accessor) }

    static func slope(_ v: [Double]) -> Double? {
        let n = v.count
        guard n >= 3 else { return nil }
        let xm = Double(n - 1) / 2, ym = v.reduce(0, +) / Double(n)
        var num = 0.0, den = 0.0
        for (i, y) in v.enumerated() {
            num += (Double(i) - xm) * (y - ym)
            den += (Double(i) - xm) * (Double(i) - xm)
        }
        return num / den
    }

    func stats(_ accessor: (Putt) -> Double?) -> MetricStats? {
        let v = values(accessor)
        guard !v.isEmpty, let lo = v.min(), let hi = v.max() else { return nil }
        let mean = v.reduce(0, +) / Double(v.count)
        let variance = v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(v.count)
        return MetricStats(n: v.count, mean: mean, std: variance.squareRoot(), min: lo, max: hi,
                           trendPerPutt: Session.slope(v))
    }

    var madeCount: Int { putts.filter { $0.made == true }.count }
    var scoredPutts: Int { putts.filter { $0.made != nil }.count }
    var makeRate: Double? { scoredPutts > 0 ? Double(madeCount) / Double(scoredPutts) : nil }

    var makeRateByDistance: [DistanceBand] {
        let bands: [(String, Double, Double)] = [("≤ 6.6 ft", 0, 6.6), ("6.6–16.4 ft", 6.6, 16.4), ("> 16.4 ft", 16.4, .infinity)]
        return bands.compactMap { label, lo, hi in
            let sel = putts.filter { p in
                guard p.made != nil, let d = p.distanceFt else { return false }
                return d > lo && d <= hi || (lo == 0 && d <= hi)
            }
            return sel.isEmpty ? nil : DistanceBand(label: label, made: sel.filter { $0.made == true }.count, putts: sel.count)
        }
    }
}

/// Sessions saved as one JSON file in the app's documents folder. Video is never stored.
@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [Session] = []
    private let url: URL

    init(url: URL? = nil) {
        self.url = url ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sessions.json")
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        sessions = (try? decoder.decode([Session].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(sessions) { try? data.write(to: url, options: .atomic) }
    }

    /// The session new putts go to: today's open session, created on demand.
    var current: Session? { sessions.first }

    func startSession(name: String? = nil) {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
        sessions.insert(Session(name: name ?? f.string(from: Date())), at: 0)
        save()
    }

    func add(_ putt: Putt) {
        if sessions.isEmpty { startSession() }
        sessions[0].putts.append(putt)
        save()
    }

    func setMade(_ made: Bool?, puttID: UUID, sessionID: UUID) {
        guard let s = sessions.firstIndex(where: { $0.id == sessionID }),
              let p = sessions[s].putts.firstIndex(where: { $0.id == puttID }) else { return }
        sessions[s].putts[p].made = made
        save()
    }

    func delete(sessionID: UUID) {
        sessions.removeAll { $0.id == sessionID }
        save()
    }

    func deletePutt(_ puttID: UUID, sessionID: UUID) {
        guard let s = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[s].putts.removeAll { $0.id == puttID }
        save()
    }
}
