import SwiftUI

@main
struct LineupApp: App {
    @StateObject private var store = LineupStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
        }
    }
}
