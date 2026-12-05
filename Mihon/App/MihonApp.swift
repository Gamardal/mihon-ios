import SwiftUI

@main
struct MihonApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var database = DatabaseStore()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(appState)
                .environmentObject(database)
                .preferredColorScheme(appState.preferredColorScheme)
        }
    }
}
