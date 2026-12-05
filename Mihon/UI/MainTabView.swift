import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var database: DatabaseStore

    var body: some View {
        TabView(selection: $appState.selectedTab) {
            LibraryView()
                .tabItem {
                    Label("Библиотека", systemImage: "books.vertical")
                }
                .tag(AppTab.library)

            UpdatesView()
                .tabItem {
                    Label("Обновления", systemImage: "bell")
                }
                .tag(AppTab.updates)

            HistoryView()
                .tabItem {
                    Label("История", systemImage: "clock.arrow.circlepath")
                }
                .tag(AppTab.history)

            BrowseView()
                .tabItem {
                    Label("Каталог", systemImage: "safari")
                }
                .tag(AppTab.browse)

            MoreView()
                .tabItem {
                    Label("Ещё", systemImage: "ellipsis.circle")
                }
                .tag(AppTab.more)
        }
        .onAppear {
            SourceManager.shared.reloadPlugins(from: database)
        }
    }
}
