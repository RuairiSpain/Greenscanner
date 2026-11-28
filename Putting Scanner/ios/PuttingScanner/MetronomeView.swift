import AVFoundation
import SwiftUI

/// Clicks at the start of the backswing, the top, and impact, with the backswing lasting `ratio` times
/// the downswing. One looping PCM buffer holds the whole cycle (clicks and the pause), so the clicks are
/// sample-accurate and do not drift. The beat lights in the UI follow a wall-clock timer and can lag the
/// audio by a few tens of milliseconds.
@MainActor
final class StrokeMetronome: ObservableObject {
    @Published var running = false
    @Published var beat = 0   // 0 idle, 1 start, 2 top, 3 impact

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var uiTask: Task<Void, Never>?
    private let sampleRate = 44100.0

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1))
    }

    /// Builds one cycle: three clicks at 0, back and back+down seconds, then silence up to total + pause.
    static func cycleSamples(total: Double, ratio: Double, pause: Double, sampleRate: Double) -> [Float] {
        let down = total / (ratio + 1)
        let back = total - down
        let length = Int((total + pause) * sampleRate)
        var samples = [Float](repeating: 0, count: length)
        let clickLen = Int(0.03 * sampleRate)
        for (offset, freq) in [(0.0, 1000.0), (back, 1000.0), (back + down, 1800.0)] {
            let start = Int(offset * sampleRate)
            for i in 0..<clickLen where start + i < length {
                let envelope = Float(1 - Double(i) / Double(clickLen))
                samples[start + i] += 0.8 * envelope * Float(sin(2 * .pi * freq * Double(i) / sampleRate))
            }
        }
        return samples
    }

    func start(total: Double, ratio: Double, pause: Double) {
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { return }
        let samples = StrokeMetronome.cycleSamples(total: total, ratio: ratio, pause: pause, sampleRate: sampleRate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
        do { try engine.start() } catch { return }
        player.play()
        running = true

        let down = total / (ratio + 1)
        let back = total - down
        uiTask = Task { [weak self] in
            let clock = ContinuousClock()
            var next = clock.now
            while !Task.isCancelled {
                for (i, offset) in [0.0, back, back + down].enumerated() {
                    try? await clock.sleep(until: next + .seconds(offset))
                    if Task.isCancelled { return }
                    self?.beat = i + 1
                }
                next = next + .seconds(total + pause)
            }
        }
    }

    func stop() {
        uiTask?.cancel()
        uiTask = nil
        player.stop()
        engine.stop()
        running = false
        beat = 0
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
            Text("Change a setting, then stop and start again to hear it.").font(.caption).foregroundStyle(.tertiary)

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
