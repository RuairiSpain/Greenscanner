import SwiftUI

/// Plays the clip in slow motion with the putter-head path drawn over it:
/// blue up to impact, green after.
struct ReplayView: View {
    @EnvironmentObject var model: AppModel
    @State private var index = 0
    @State private var playing = false
    @State private var speed = 0.25

    private let ticker = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()
    @State private var accumulator = 0.0

    var body: some View {
        if let clip = model.clip, let result = model.result, let series = result.series {
            VStack(spacing: 12) {
                let frame = clip.frames[min(index, clip.frames.count - 1)]
                ZStack {
                    if let image = frame.uiImage() {
                        Image(uiImage: image).resizable().interpolation(.medium)
                    }
                    GeometryReader { geo in
                        let scale = geo.size.width / CGFloat(frame.width)
                        Canvas { ctx, _ in
                            drawPath(ctx, series: series, upTo: index, scale: scale)
                        }
                    }
                }
                .aspectRatio(CGFloat(frame.width) / CGFloat(frame.height), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                HStack {
                    Text(String(format: "%+.3f s", index < series.t.count ? series.t[index] : 0))
                        .font(.caption.monospacedDigit())
                    Spacer()
                    Text("frame \(index + 1)/\(clip.frames.count)").font(.caption.monospacedDigit())
                }
                .foregroundStyle(.secondary)

                Slider(value: Binding(get: { Double(index) }, set: { index = Int($0); playing = false }),
                       in: 0...Double(max(1, clip.frames.count - 1)), step: 1)

                HStack {
                    Button { playing.toggle() } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { step(-1) } label: { Image(systemName: "backward.frame.fill") }.buttonStyle(.bordered)
                    Button { step(1) } label: { Image(systemName: "forward.frame.fill") }.buttonStyle(.bordered)
                    Spacer()
                    Picker("Speed", selection: $speed) {
                        Text("0.1×").tag(0.1); Text("0.25×").tag(0.25); Text("0.5×").tag(0.5); Text("1×").tag(1.0)
                    }
                    .pickerStyle(.segmented).frame(maxWidth: 220)
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Replay")
            .onAppear { jumpToImpact(series) }
            .onReceive(ticker) { _ in tick(clip: clip) }
        }
    }

    private func jumpToImpact(_ s: StrokeSeries) {
        if let i = s.t.indices.min(by: { abs(s.t[$0]) < abs(s.t[$1]) }) { index = max(0, i - 12) }
    }

    private func step(_ d: Int) {
        playing = false
        index = max(0, min((model.clip?.frames.count ?? 1) - 1, index + d))
    }

    /// Advances by real time scaled by the speed, so a 240 fps clip at 0.25x plays at 60 frames per second.
    private func tick(clip: VideoClip) {
        guard playing else { return }
        accumulator += (1.0 / 60.0) * speed * clip.fps
        let whole = Int(accumulator)
        if whole > 0 {
            accumulator -= Double(whole)
            if index + whole >= clip.frames.count - 1 { index = clip.frames.count - 1; playing = false } else { index += whole }
        }
    }

    private func drawPath(_ ctx: GraphicsContext, series: StrokeSeries, upTo i: Int, scale: CGFloat) {
        guard series.xPx.count == series.t.count, !series.xPx.isEmpty else { return }
        let impact = series.t.indices.min(by: { abs(series.t[$0]) < abs(series.t[$1]) }) ?? 0
        var back = Path(), forward = Path()
        var started = false, startedF = false
        var last: CGPoint?
        for j in 0...min(i, series.xPx.count - 1) where series.xPx[j].isFinite && series.yPx[j].isFinite {
            let p = CGPoint(x: series.xPx[j] * scale, y: series.yPx[j] * scale)
            last = p
            if j <= impact {
                if started { back.addLine(to: p) } else { back.move(to: p); started = true }
            } else {
                if startedF { forward.addLine(to: p) } else {
                    forward.move(to: back.currentPoint ?? p)
                    forward.addLine(to: p)
                    startedF = true
                }
            }
        }
        ctx.stroke(back, with: .color(.cyan), lineWidth: 2)
        ctx.stroke(forward, with: .color(.green), lineWidth: 2)
        if let p = last { ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(.yellow), lineWidth: 2) }
    }
}
