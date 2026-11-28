import Foundation

/// The score targets the user has chosen, saved in UserDefaults.
@MainActor
final class TargetsStore: ObservableObject {
    @Published var targets: Targets {
        didSet { save() }
    }
    private let defaults: UserDefaults
    private let key = "scoreTargets"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key), let t = try? JSONDecoder().decode(Targets.self, from: data) {
            targets = t
        } else {
            targets = Targets()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(targets) { defaults.set(data, forKey: key) }
    }

    func reset() { targets = Targets() }
}
