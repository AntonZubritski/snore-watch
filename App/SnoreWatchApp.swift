import SwiftUI

@main
struct SnoreWatchApp: App {
    @StateObject private var store: NightStore
    @StateObject private var recorder: NightRecorder
    @StateObject private var analyzer: SnoreAnalyzer

    init() {
        let store = NightStore()
        _store = StateObject(wrappedValue: store)
        _recorder = StateObject(wrappedValue: NightRecorder(store: store))
        _analyzer = StateObject(wrappedValue: SnoreAnalyzer(store: store))
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .environmentObject(recorder)
                .environmentObject(analyzer)
        }
    }
}
