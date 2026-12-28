import SwiftUI

struct UpdatesView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var database: DatabaseStore
    @State private var isRefreshing = false

    private var recentChapters: [(manga: MangaRecord, chapter: ChapterRecord)] {
        database.libraryMangas
            .flatMap { manga in
                database.chapters(for: manga.uniqueKey).map { (manga: manga, chapter: $0) }
            }
            .sorted { lhs, rhs in
                (lhs.chapter.dateUpload ?? .distantPast) > (rhs.chapter.dateUpload ?? .distantPast)
            }
            .prefix(60)
            .map { $0 }
    }

    var body: some View {
        NavigationStack {
            Group {
                if database.libraryMangas.isEmpty {
                    EmptyStateView(
                        title: "Нет обновлений",
                        systemImage: "bell.slash",
                        description: "Добавьте мангу в библиотеку, чтобы отслеживать новые главы."
                    )
                } else if recentChapters.isEmpty {
                    EmptyStateView(
                        title: "Главы ещё не загружены",
                        systemImage: "arrow.clockwise",
                        description: "Нажмите кнопку обновления вверху, чтобы проверить новые главы."
                    )
                } else {
                    List {
                        ForEach(recentChapters, id: \.chapter.uniqueKey) { item in
                            NavigationLink {
                                MangaDetailView(sManga: item.manga.toSManga())
                            } label: {
                                HStack(spacing: 12) {
                                    MangaCoverView(urlString: item.manga.thumbnailUrl)
                                        .frame(width: 44)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.manga.title)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        Text(item.chapter.name)
                                            .font(.caption)
                                            .foregroundStyle(item.chapter.isRead ? .secondary : .primary)
                                            .lineLimit(1)
                                        if let date = item.chapter.dateUpload {
                                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Обновления")
            .refreshable {
                await refreshAllLibrary()
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await refreshAllLibrary() }
                    } label: {
                        if isRefreshing {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(isRefreshing || database.libraryMangas.isEmpty)
                }
            }
        }
    }

    private func refreshAllLibrary() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        for manga in database.libraryMangas {
            guard let source = SourceManager.shared.source(for: manga.sourceId) else { continue }
            let sManga = manga.toSManga()
            guard let fetched = try? await source.fetchChapterList(sManga) else { continue }
            let newlyAdded = database.upsertChapters(mangaUniqueKey: manga.uniqueKey, fetched: fetched)
            if appState.notificationsEnabled && !newlyAdded.isEmpty {
                NotificationManager.shared.notifyNewChapters(mangaTitle: manga.title, chapters: newlyAdded)
            }
        }
    }
}
