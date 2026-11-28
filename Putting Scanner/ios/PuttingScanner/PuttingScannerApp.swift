import SwiftUI

@main
struct PuttingScannerApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var store = SessionStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}
