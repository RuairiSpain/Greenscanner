import AudioToolbox
import SwiftUI
import UIKit

/// Clicks at the start of the backswing, the top, and impact, with the backswing lasting `ratio` times
/// the downswing. Timing comes from the monotonic clock, so it does not drift, but system sounds have
/// some latency; treat it as a practice aid, not a measurement.
@MainActor
final class StrokeMetronome: ObservableObject {
    @Published var running = false
    @Published var beat = 0   // 0 idle, 1 start, 2 top, 3 impact
    private var task: Task<Void, Never>?

    func start(total: Double, ratio: Double, pause: Double) {
        stop()
        running = true
        let down = total / (ratio + 1)
        let back = total - down
        task = Task { [weak self] in
            let clock = ContinuousClock()
            var next = clock.now
            while !Task.isCancelled {
                for (i, offset) in [0.0, back, back + down].enumerated() {
                    let when = next + .seconds(offset)
                    try? await clock.sleep(until: when)
                    if Task.isCancelled { return }
                    self?.click(i + 1)
                }
                next = next + .seconds(total + pause)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        running = false
        beat = 0
    }

    private func click(_ n: Int) {
        beat = n
        AudioServicesPlaySystemSound(n == 3 ? 1105 : 1104)
        UIImpactFeedbackGenerator(style: n == 3 ? .heavy : .light).impactOccurred()
    }
}

struct MetronomeView: View {
    @StateObject private var metronome = StrokeMetronome()
    @State private var total = 1.0
    @State private var ratio = 2.0
    @State private var pause = 2.0

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 12) {
                ForEach(1...3, id: \.self) { n in
                    VStack {
                        Circle().fill(metronome.beat == n ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: 44, height: 44)
                        Text(["Start", "Top", "Impact"][n - 1]).font(.caption)
                    }
                }
            }
            .padding(.top, 24)

            GroupBox {
                VStack(alignment: .leading) {
                    Text("Back + down: \(total, specifier: "%.2f") s").font(.footnote.monospacedDigit())
                    Slider(value: $total, in: 0.6...1.8, step: 0.05)
                    Text("Backswing : downswing = \(ratio, specifier: "%.1f") : 1").font(.footnote.monospacedDigit())
                    Slider(value: $ratio, in: 1.0...3.0, step: 0.1)
                    Text("Pause between strokes: \(pause, specifier: "%.0f") s").font(.footnote.monospacedDigit())
                    Slider(value: $pause, in: 1...6, step: 1)
                }
            }
            Text("Backswing \(total - total / (ratio + 1), specifier: "%.2f") s, downswing \(total / (ratio + 1), specifier: "%.2f") s")
                .foregroundStyle(.secondary).font(.callout.monospacedDigit())

            Button {
                if metronome.running { metronome.stop() } else { metronome.start(total: total, ratio: ratio, pause: pause) }
            } label: {
                Label(metronome.running ? "Stop" : "Start", systemImage: metronome.running ? "stop.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            Spacer()
        }
        .padding()
        .navigationTitle("Tempo metronome")
        .onDisappear { metronome.stop() }
    }
}
