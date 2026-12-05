import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var database: DatabaseStore

    @State private var searchText = ""
    @State private var onlyUnread = false
    @State private var showingMangaLibImport = false

    private var filteredMangas: [MangaRecord] {
        database.libraryMangas.filter { manga in
            let matchesSearch = searchText.isEmpty ||
                manga.title.localizedCaseInsensitiveContains(searchText)
            let matchesUnread = !onlyUnread || database.unreadCount(for: manga.uniqueKey) > 0
            return matchesSearch && matchesUnread
        }
    }

    private var columns: [GridItem] {
        let count = max(2, min(5, appState.libraryColumnsCount))
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    var body: some View {
        NavigationStack {
            Group {
                if filteredMangas.isEmpty {
                    EmptyStateView(
                        title: "Библиотека пуста",
                        systemImage: "books.vertical",
                        description: "Откройте вкладку «Каталог», чтобы найти мангу и добавить её в библиотеку.",
                        actionTitle: "Перейти в каталог"
                    ) {
                        appState.selectedTab = .browse
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(filteredMangas) { manga in
                                NavigationLink {
                                    MangaDetailView(sManga: manga.toSManga())
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        MangaCoverView(
                                            urlString: manga.thumbnailUrl,
                                            unreadCount: database.unreadCount(for: manga.uniqueKey),
                                            showUnreadBadge: appState.showUnreadBadge
                                        )
                                        Text(manga.title)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Библиотека")
            .searchable(text: $searchText, prompt: "Поиск в библиотеке")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Toggle("Только с непрочитанными", isOn: $onlyUnread)
                        Divider()
                        Stepper("Колонок: \(appState.libraryColumnsCount)", value: $appState.libraryColumnsCount, in: 2...5)
                        Divider()
                        Button {
                            showingMangaLibImport = true
                        } label: {
                            Label("Импорт с MangaLib", systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                    }
                }
            }
            .sheet(isPresented: $showingMangaLibImport) {
                NavigationStack {
                    MangaLibImportView()
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                Button("Закрыть") {
                                    showingMangaLibImport = false
                                }
                            }
                        }
                }
            }
        }
    }
}
