import Charts
import SwiftUI

struct ResultsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: SessionStore
    @EnvironmentObject var targetsStore: TargetsStore

    var body: some View {
        if let r = model.result {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    metricGrid(r)
                    scoreSection(r)
                    if !r.warnings.isEmpty { warnings(r) }
                    HStack {
                        NavigationLink(destination: ReplayView()) {
                            Label("Replay", systemImage: "play.rectangle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    madeControl
                    if let s = r.series {
                        SpeedChart(series: s, units: model.units)
                        PathChart(series: s, units: model.units)
                        FaceChart(series: s)
                    }
                    StrikeDiagram(offsetMm: r.strikeOffsetMm, sideKnown: r.strikeSideKnown)
                    Picker("Units", selection: $model.units) {
                        ForEach(UnitPreference.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if let url = model.exportJSON() {
                        ShareLink(item: url) { Label("Export JSON", systemImage: "square.and.arrow.up") }
                    }
                }
                .padding()
            }
        }
    }

    private func metricGrid(_ r: StrokeResult) -> some View {
        let u = model.units
        let tempo = (r.tempoBackS != nil && r.tempoForwardS != nil)
            ? String(format: "%.2f/%.2f", r.tempoBackS!, r.tempoForwardS!) : "–"
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            Tile(title: "TEMPO", value: tempo, unit: "s", note: r.tempoRatio.map { String(format: "back ÷ forward %.2f", $0) })
            Tile(title: "BACK : DOWN", value: Fmt.value(r.backswingRatio, digits: 2), unit: ": 1",
                 note: r.tempoDownS.map { String(format: "down %.2f s", $0) })
            Tile(title: "BACK", value: u.length(r.backIn), unit: u.lengthUnit)
            Tile(title: "FOLLOW", value: u.length(r.followIn), unit: u.lengthUnit)
            Tile(title: "PUTTER", value: u.speed(r.putterSpeedMph), unit: u.speedUnit)
            Tile(title: "FACE", value: Fmt.value(r.faceDeg, signed: true), unit: "°", note: lowNote(r, "face") ?? "+ aimed right")
            Tile(title: "PATH", value: Fmt.value(r.pathDeg, signed: true), unit: "°", note: lowNote(r, "path") ?? "+ travelling right")
            Tile(title: "FACE TO PATH", value: Fmt.value(r.faceToPathDeg, signed: true), unit: "°")
            Tile(title: "BALL DIR.", value: Fmt.value(r.ballDirDeg, signed: true), unit: "°", note: lowNote(r, "ball_dir"))
            Tile(title: "BALL", value: u.speed(r.ballSpeedMph), unit: u.speedUnit)
            Tile(title: "SMASH", value: Fmt.value(r.smashFactor, digits: 2), unit: "")
            Tile(title: "ROT. TOP", value: Fmt.value(r.faceRotationTopDeg, signed: true), unit: "°",
                 note: lowNote(r, "face"))
            Tile(title: "STRIKE", value: Fmt.value(r.strikeOffsetMm, signed: true), unit: "mm",
                 note: r.strikeSideKnown ? "+ toe  – heel" : "toe/heel assumed")
        }
    }

    /// A short note under a tile when the engine has little evidence for that metric.
    private func lowNote(_ r: StrokeResult, _ key: String) -> String? {
        guard let c = r.confidence[key], c < 0.5 else { return nil }
        return "low confidence"
    }

    private func scoreSection(_ r: StrokeResult) -> some View {
        let scores = Scoring.score(r, targets: targetsStore.targets)
        let order = ["rhythm", "face", "path", "face_to_path", "strike"]
        let titles = ["rhythm": "Rhythm (back : down)", "face": "Face at impact", "path": "Path",
                      "face_to_path": "Face to path", "strike": "Strike"]
        return GroupBox("Scores") {
            VStack(spacing: 8) {
                ForEach(order.filter { scores[$0] != nil }, id: \.self) { key in
                    let s = scores[key]!
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(titles[key] ?? key).font(.footnote)
                            Spacer()
                            Text("\(Int(s.score.rounded())) · \(s.rating)").font(.footnote.monospacedDigit())
                        }
                        ProgressView(value: s.score, total: 100)
                            .tint(s.score >= 65 ? .green : s.score >= 40 ? .yellow : .red)
                    }
                }
            }
        }
    }

    /// The putt was saved automatically; this marks it made or missed, or removes it from the session.
    @ViewBuilder private var madeControl: some View {
        if let last = model.lastPutt,
           let session = store.sessions.first(where: { $0.id == last.sessionID }),
           let putt = session.putts.first(where: { $0.id == last.puttID }) {
            GroupBox("Saved to \(session.name)") {
                VStack(spacing: 8) {
                    Picker("Result", selection: Binding(
                        get: { putt.made == true ? 1 : putt.made == false ? 2 : 0 },
                        set: { store.setMade($0 == 1 ? true : $0 == 2 ? false : nil, puttID: last.puttID, sessionID: last.sessionID) })) {
                        Text("Not scored").tag(0)
                        Text("Made").tag(1)
                        Text("Missed").tag(2)
                    }
                    .pickerStyle(.segmented)
                    Button("Remove from session", role: .destructive) {
                        store.deletePutt(last.puttID, sessionID: last.sessionID)
                        model.lastPutt = nil
                    }
                    .font(.footnote)
                }
            }
        }
    }

    private func warnings(_ r: StrokeResult) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(r.warnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct Tile: View {
    let title: String
    let value: String
    let unit: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2.weight(.semibold)).tracking(1.5).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.title2.weight(.semibold).monospacedDigit())
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
            Text(note ?? " ").font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct Sample: Identifiable {
    let id: Int
    let x: Double
    let y: Double
}

private func samples(_ xs: [Double], _ ys: [Double]) -> [Sample] {
    var out: [Sample] = []
    for i in 0..<min(xs.count, ys.count) where xs[i].isFinite && ys[i].isFinite {
        out.append(Sample(id: i, x: xs[i], y: ys[i]))
    }
    return out
}

/// Head speed against time, 0 at impact.
struct SpeedChart: View {
    let series: StrokeSeries
    let units: UnitPreference

    var body: some View {
        let factor = units == .imperial ? 1.0 : 0.44704
        let data = samples(series.t, series.speedMph.map { $0 * factor })
        GroupBox("Putter speed (\(units.speedUnit))") {
            Chart {
                ForEach(data) { s in
                    LineMark(x: .value("Time", s.x), y: .value("Speed", s.y))
                        .interpolationMethod(.catmullRom)
                }
                RuleMark(x: .value("Impact", 0)).foregroundStyle(.yellow).lineStyle(StrokeStyle(dash: [4, 3]))
            }
            .chartXAxisLabel("seconds from impact")
            .frame(height: 160)
        }
    }
}

/// Head position along the line against across the line, seen from above.
struct PathChart: View {
    let series: StrokeSeries
    let units: UnitPreference

    var body: some View {
        let factor = units == .imperial ? 1.0 : 2.54
        let data = samples(series.alongIn.map { $0 * factor }, series.lateralIn.map { $0 * factor })
        GroupBox("Putter path (\(units.lengthUnit))") {
            Chart {
                ForEach(data) { s in
                    LineMark(x: .value("Along line", s.x), y: .value("Across line", s.y))
                }
                PointMark(x: .value("Along line", 0.0), y: .value("Across line", 0.0)).foregroundStyle(.yellow)
            }
            .chartXAxisLabel("toward target")
            .chartYAxisLabel("golfer's right")
            .chartYScale(domain: .automatic(includesZero: true))
            .frame(height: 160)
        }
    }
}

struct FaceChart: View {
    let series: StrokeSeries

    var body: some View {
        let data = samples(series.t, series.faceDeg)
        GroupBox("Face angle (°, + aimed right)") {
            Chart {
                ForEach(data) { s in
                    LineMark(x: .value("Time", s.x), y: .value("Face", s.y))
                }
                RuleMark(x: .value("Impact", 0)).foregroundStyle(.yellow).lineStyle(StrokeStyle(dash: [4, 3]))
                RuleMark(y: .value("Square", 0.0)).foregroundStyle(.secondary)
            }
            .chartXAxisLabel("seconds from impact")
            .frame(height: 140)
        }
    }
}

/// Putter face with a dot where the ball was struck.
struct StrikeDiagram: View {
    let offsetMm: Double?
    let sideKnown: Bool

    var body: some View {
        GroupBox("Strike position") {
            VStack(spacing: 6) {
                Canvas { ctx, size in
                    let face = CGRect(x: 16, y: size.height / 2 - 18, width: size.width - 32, height: 36)
                    ctx.stroke(Path(roundedRect: face, cornerRadius: 8), with: .color(.secondary), lineWidth: 2)
                    ctx.stroke(Path { p in
                        p.move(to: CGPoint(x: face.midX, y: face.minY - 6))
                        p.addLine(to: CGPoint(x: face.midX, y: face.maxY + 6))
                    }, with: .color(.secondary.opacity(0.6)), lineWidth: 1)
                    if let off = offsetMm {
                        // +/- 30 mm across the half length of the drawn face.
                        let x = face.midX + CGFloat(max(-30, min(30, off)) / 30) * (face.width / 2 - 10)
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 7, y: face.midY - 7, width: 14, height: 14)), with: .color(.yellow))
                    }
                }
                .frame(height: 70)
                HStack {
                    Text("HEEL"); Spacer(); Text("TOE")
                }
                .font(.caption2).tracking(1.5).foregroundStyle(.secondary)
                if !sideKnown {
                    Text("The shaft was not visible, so which side is the toe is assumed.")
                        .font(.caption2).foregroundStyle(.orange)
                }
            }
        }
    }
}
