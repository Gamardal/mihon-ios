import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var database: DatabaseStore

    private var sortedHistory: [ReadingHistoryRecord] {
        database.history.sorted { $0.lastReadAt > $1.lastReadAt }
    }

    var body: some View {
        NavigationStack {
            Group {
                if sortedHistory.isEmpty {
                    EmptyStateView(
                        title: "История пуста",
                        systemImage: "clock.arrow.circlepath",
                        description: "Здесь появятся недавно прочитанные главы."
                    )
                } else {
                    List {
                        ForEach(sortedHistory) { item in
                            NavigationLink {
                                MangaDetailView(
                                    sManga: SManga(
                                        sourceId: item.sourceId,
                                        url: item.mangaUrl,
                                        title: item.mangaTitle,
                                        author: nil,
                                        artist: nil,
                                        description: nil,
                                        genres: [],
                                        status: .unknown,
                                        thumbnailUrl: item.mangaThumbnailUrl
                                    )
                                )
                            } label: {
                                HStack(spacing: 12) {
                                    MangaCoverView(urlString: item.mangaThumbnailUrl)
                                        .frame(width: 48)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.mangaTitle)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        Text(item.chapterName)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Text("Стр. \(item.lastPageRead + 1) • \(item.lastReadAt.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .onDelete { offsets in
                            database.deleteHistory(at: offsets, sortedHistory: sortedHistory)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("История")
            .toolbar {
                if !sortedHistory.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Очистить", role: .destructive) {
                            database.clearHistory()
                        }
                    }
                }
            }
        }
    }
}
