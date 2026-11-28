import SwiftUI

@main
struct PuttingScannerApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var store = SessionStore()
    @StateObject private var targets = TargetsStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(store)
                .environmentObject(targets)
                .onAppear { model.store = store }
                .preferredColorScheme(.dark)
        }
    }
}
