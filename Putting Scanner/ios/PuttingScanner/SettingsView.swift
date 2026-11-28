import SwiftUI

/// Lets the user move the points at which each score reaches 0, and the target rhythm ratio.
struct SettingsView: View {
    @EnvironmentObject var targetsStore: TargetsStore

    var body: some View {
        Form {
            Section {
                stepper("Target backswing : downswing", value: $targetsStore.targets.backswingRatio, range: 1...4, step: 0.1, format: "%.1f : 1")
                stepper("Ratio error that scores 0", value: $targetsStore.targets.backswingTolerance, range: 0.2...3, step: 0.1, format: "± %.1f")
            } header: { Text("Rhythm") } footer: {
                Text("Many coaches use 2 : 1. The rhythm score is 100 at the target and falls linearly to 0 at the error you set.")
            }
            Section("Angles: error that scores 0") {
                stepper("Face", value: $targetsStore.targets.faceZeroAt, range: 0.5...10, step: 0.5, format: "± %.1f°")
                stepper("Path", value: $targetsStore.targets.pathZeroAt, range: 0.5...10, step: 0.5, format: "± %.1f°")
                stepper("Face to path", value: $targetsStore.targets.faceToPathZeroAt, range: 0.5...10, step: 0.5, format: "± %.1f°")
            }
            Section("Strike: offset that scores 0") {
                stepper("Toe or heel", value: $targetsStore.targets.strikeZeroAtMm, range: 3...40, step: 1, format: "± %.0f mm")
            }
            Section {
                Button("Reset to defaults", role: .destructive) { targetsStore.reset() }
            } footer: {
                Text("Defaults are starting points, not tour data.")
            }
        }
        .navigationTitle("Score targets")
    }

    private func stepper(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, format: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value.wrappedValue)).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}
