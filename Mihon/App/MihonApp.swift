import SwiftUI
import BackgroundTasks

@main
struct MihonApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var database = DatabaseStore()
    @Environment(\.scenePhase) private var scenePhase

    @State private var didRegisterBGTask = false

    private let refreshTaskId = "app.mihon.ios.refresh"

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(appState)
                .environmentObject(database)
                .preferredColorScheme(appState.preferredColorScheme)
                .onAppear {
                    if !didRegisterBGTask {
                        didRegisterBGTask = true
                        registerBackgroundRefresh()
                    }
                }
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                Task { await checkUpdatesIfNeeded() }
            } else if newPhase == .background {
                scheduleBackgroundRefresh()
            }
        }
    }

    private func checkUpdatesIfNeeded() async {
        guard appState.notificationsEnabled, !database.libraryMangas.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        guard now - appState.lastAutoRefreshTimestamp > 1800 else { return }
        appState.lastAutoRefreshTimestamp = now

        for manga in database.libraryMangas.prefix(30) {
            guard let source = SourceManager.shared.source(for: manga.sourceId) else { continue }
            guard let fetched = try? await source.fetchChapterList(manga.toSManga()) else { continue }
            let newlyAdded = database.upsertChapters(mangaUniqueKey: manga.uniqueKey, fetched: fetched)
            if !newlyAdded.isEmpty {
                NotificationManager.shared.notifyNewChapters(mangaTitle: manga.title, chapters: newlyAdded)
            }
        }
    }

    private func registerBackgroundRefresh() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshTaskId, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            scheduleBackgroundRefresh()
            let workTask = Task { @MainActor in
                await checkUpdatesIfNeeded()
                refreshTask.setTaskCompleted(success: true)
            }
            refreshTask.expirationHandler = {
                workTask.cancel()
            }
        }
    }

    private func scheduleBackgroundRefresh() {
        guard appState.notificationsEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
