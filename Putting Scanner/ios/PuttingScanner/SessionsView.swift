import Charts
import SwiftUI

struct SessionsView: View {
    @EnvironmentObject var store: SessionStore

    var body: some View {
        List {
            if store.sessions.isEmpty {
                Text("No sessions yet. Analyse a stroke and tap Save to session.").foregroundStyle(.secondary)
            }
            ForEach(store.sessions) { session in
                NavigationLink(destination: SessionDetailView(sessionID: session.id)) {
                    VStack(alignment: .leading) {
                        Text(session.name).font(.headline)
                        Text("\(session.putts.count) putts" + (session.makeRate.map { String(format: " · %.0f%% made", $0 * 100) } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { offsets in
                for i in offsets { store.delete(sessionID: store.sessions[i].id) }
            }
        }
        .navigationTitle("Sessions")
        .toolbar {
            Button { store.startSession() } label: { Label("New session", systemImage: "plus") }
        }
    }
}

struct SessionDetailView: View {
    @EnvironmentObject var store: SessionStore
    let sessionID: UUID
    @State private var selected = "ball_dir"

    private var session: Session? { store.sessions.first { $0.id == sessionID } }

    var body: some View {
        if let session {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header(session)
                    metricPicker(session)
                    SpreadChart(session: session, metricKey: selected)
                    statsTable(session)
                    if !session.makeRateByDistance.isEmpty { distanceTable(session) }
                    puttList(session)
                }
                .padding()
            }
            .navigationTitle(session.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func header(_ s: Session) -> some View {
        HStack(spacing: 12) {
            Tile(title: "PUTTS", value: "\(s.putts.count)", unit: "")
            Tile(title: "MADE", value: s.makeRate.map { String(format: "%.0f", $0 * 100) } ?? "–", unit: "%",
                 note: s.scoredPutts > 0 ? "\(s.madeCount) of \(s.scoredPutts)" : nil)
        }
    }

    private func metricPicker(_ s: Session) -> some View {
        Picker("Metric", selection: $selected) {
            ForEach(Session.metrics, id: \.key) { m in Text(m.title).tag(m.key) }
        }
        .pickerStyle(.menu)
    }

    private func statsTable(_ s: Session) -> some View {
        GroupBox("Spread and trend") {
            VStack(spacing: 6) {
                HStack {
                    Text("").frame(maxWidth: .infinity, alignment: .leading)
                    Text("mean").frame(width: 56, alignment: .trailing)
                    Text("± std").frame(width: 56, alignment: .trailing)
                    Text("trend").frame(width: 56, alignment: .trailing)
                }
                .font(.caption2).foregroundStyle(.secondary)
                ForEach(Session.metrics, id: \.key) { m in
                    if let st = s.stats(m.value) {
                        HStack {
                            Text("\(m.title) (\(m.unit))").frame(maxWidth: .infinity, alignment: .leading)
                            Text(String(format: "%.1f", st.mean)).frame(width: 56, alignment: .trailing)
                            Text(String(format: "%.1f", st.std)).frame(width: 56, alignment: .trailing)
                            Text(st.trendPerPutt.map { String(format: "%+.2f", $0) } ?? "–").frame(width: 56, alignment: .trailing)
                        }
                        .font(.caption.monospacedDigit())
                    }
                }
            }
        }
    }

    private func distanceTable(_ s: Session) -> some View {
        GroupBox("Make rate by distance") {
            VStack(spacing: 6) {
                ForEach(s.makeRateByDistance, id: \.label) { b in
                    HStack {
                        Text(b.label)
                        Spacer()
                        Text("\(b.made)/\(b.putts)").monospacedDigit()
                    }
                    .font(.callout)
                }
            }
        }
    }

    private func puttList(_ s: Session) -> some View {
        GroupBox("Putts") {
            VStack(spacing: 8) {
                ForEach(Array(s.putts.enumerated()), id: \.element.id) { i, p in
                    HStack {
                        Text("#\(i + 1)").font(.caption.monospacedDigit()).frame(width: 30, alignment: .leading)
                        Text(String(format: "face %@  path %@  ball %@",
                                    Fmt.value(p.faceDeg, signed: true), Fmt.value(p.pathDeg, signed: true),
                                    Fmt.value(p.ballDirDeg, signed: true)))
                            .font(.caption.monospacedDigit())
                        Spacer()
                        Menu {
                            Button("Made") { store.setMade(true, puttID: p.id, sessionID: s.id) }
                            Button("Missed") { store.setMade(false, puttID: p.id, sessionID: s.id) }
                            Button("Clear") { store.setMade(nil, puttID: p.id, sessionID: s.id) }
                            Button("Delete", role: .destructive) { store.deletePutt(p.id, sessionID: s.id) }
                        } label: {
                            Image(systemName: p.made == true ? "checkmark.circle.fill" : p.made == false ? "xmark.circle.fill" : "circle.dashed")
                                .foregroundStyle(p.made == true ? .green : p.made == false ? .red : .secondary)
                        }
                    }
                }
            }
        }
    }
}

/// One dot per putt for the chosen metric, with the mean as a line. Shows dispersion and drift at a glance.
struct SpreadChart: View {
    let session: Session
    let metricKey: String

    var body: some View {
        let metric = Session.metrics.first { $0.key == metricKey } ?? Session.metrics[0]
        let points = session.putts.enumerated().compactMap { i, p in metric.value(p).map { (i + 1, $0, p.made) } }
        let mean = session.stats(metric.value)?.mean
        GroupBox("\(metric.title) (\(metric.unit)) per putt") {
            if points.isEmpty {
                Text("No putts with this metric.").font(.caption).foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(points, id: \.0) { n, v, made in
                        PointMark(x: .value("Putt", n), y: .value(metric.title, v))
                            .foregroundStyle(made == true ? Color.green : made == false ? Color.red : Color.accentColor)
                    }
                    if let mean {
                        RuleMark(y: .value("Mean", mean)).foregroundStyle(.secondary).lineStyle(StrokeStyle(dash: [4, 3]))
                    }
                }
                .chartXAxisLabel("putt")
                .frame(height: 170)
            }
        }
    }
}
