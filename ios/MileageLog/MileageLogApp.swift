import SwiftUI

@main
struct MileageLogApp: App {
    @StateObject private var store: TripStore
    @StateObject private var recorder: Recorder
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let s = TripStore()
        _store = StateObject(wrappedValue: s)
        _recorder = StateObject(wrappedValue: Recorder(store: s))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(recorder)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { recorder.persist() }
        }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            DriveView().tabItem { Label("Drive", systemImage: "car.fill") }
            TripsView().tabItem { Label("Trips", systemImage: "list.bullet.rectangle") }
        }
        .tint(Theme.green)
    }
}

enum Theme {
    static let green = Color(red: 0, green: 0.376, blue: 0.227)
    static let yellow = Color(red: 1, green: 0.78, blue: 0.17)
    static let uiGreen = UIColor(red: 0, green: 0.376, blue: 0.227, alpha: 1)
}
