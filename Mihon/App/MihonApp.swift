import SwiftUI
import BackgroundTasks

@main
struct MihonApp: App {
    @StateObject private var appState: AppState
    @StateObject private var database: DatabaseStore
    @Environment(\.scenePhase) private var scenePhase

    private static let refreshTaskId = "app.mihon.ios.refresh"
    private static var isBGTaskRegistered = false

    init() {
        let state = AppState()
        let db = DatabaseStore()
        _appState = StateObject(wrappedValue: state)
        _database = StateObject(wrappedValue: db)

        if !Self.isBGTaskRegistered {
            Self.isBGTaskRegistered = true
            BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskId, using: nil) { task in
                guard let refreshTask = task as? BGAppRefreshTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                let workTask = Task { @MainActor in
                    Self.scheduleBackgroundRefresh(enabled: state.notificationsEnabled)
                    await Self.performLibraryUpdateCheck(appState: state, database: db)
                    refreshTask.setTaskCompleted(success: !Task.isCancelled)
                }
                refreshTask.expirationHandler = {
                    workTask.cancel()
                }
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(appState)
                .environmentObject(database)
                .preferredColorScheme(appState.preferredColorScheme)
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                Task {
                    await Self.performLibraryUpdateCheck(appState: appState, database: database)
                }
            } else if newPhase == .background {
                Self.scheduleBackgroundRefresh(enabled: appState.notificationsEnabled)
            }
        }
    }

    @MainActor
    private static func performLibraryUpdateCheck(appState: AppState, database: DatabaseStore) async {
        guard appState.notificationsEnabled, !database.libraryMangas.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        guard now - appState.lastAutoRefreshTimestamp > 1800 else { return }
        appState.lastAutoRefreshTimestamp = now

        for manga in database.libraryMangas.prefix(30) {
            if Task.isCancelled { break }
            guard let source = SourceManager.shared.source(for: manga.sourceId) else { continue }
            guard let fetched = try? await source.fetchChapterList(manga.toSManga()) else { continue }
            if Task.isCancelled { break }
            let newlyAdded = database.upsertChapters(mangaUniqueKey: manga.uniqueKey, fetched: fetched)
            if !newlyAdded.isEmpty {
                NotificationManager.shared.notifyNewChapters(mangaTitle: manga.title, chapters: newlyAdded)
            }
        }
    }

    private static func scheduleBackgroundRefresh(enabled: Bool) {
        guard enabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
