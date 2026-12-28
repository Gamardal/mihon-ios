import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var database: DatabaseStore

    @State private var searchText = ""
    @State private var onlyUnread = false
    @State private var selectedCategory: LibraryCategory? = nil // nil = Все
    @State private var showingMangaLibImport = false

    private var filteredMangas: [MangaRecord] {
        database.libraryMangas.filter { manga in
            let matchesCategory = selectedCategory == nil || manga.libraryCategory == selectedCategory
            let matchesSearch = searchText.isEmpty ||
                manga.title.localizedCaseInsensitiveContains(searchText)
            let matchesUnread = !onlyUnread || database.unreadCount(for: manga.uniqueKey) > 0
            return matchesCategory && matchesSearch && matchesUnread
        }
    }

    private var columns: [GridItem] {
        let count = max(2, min(5, appState.libraryColumnsCount))
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    private var visibleCategories: [LibraryCategory] {
        LibraryCategory.allCases.filter { category in
            database.libraryMangas.contains { $0.libraryCategory == category }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !database.libraryMangas.isEmpty {
                    categoryTabsBar
                }

                if filteredMangas.isEmpty {
                    EmptyStateView(
                        title: database.libraryMangas.isEmpty ? "Библиотека пуста" : "В этой категории пусто",
                        systemImage: "books.vertical",
                        description: database.libraryMangas.isEmpty
                            ? "Откройте вкладку «Каталог», чтобы найти мангу, или импортируйте закладки с MangaLib."
                            : "Попробуйте выбрать другую категорию или изменить фильтры.",
                        actionTitle: database.libraryMangas.isEmpty ? "Перейти в каталог" : nil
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
                        Picker("Колонок в сетке", selection: $appState.libraryColumnsCount) {
                            ForEach(2...5, id: \.self) { count in
                                Text("\(count) колонки").tag(count)
                            }
                        }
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

    private var categoryTabsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: "Все", count: database.libraryMangas.count, isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                }

                ForEach(visibleCategories) { category in
                    let count = database.libraryMangas.filter { $0.libraryCategory == category }.count
                    categoryChip(title: category.title, count: count, isSelected: selectedCategory == category) {
                        selectedCategory = category
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .background(Color(.systemBackground))
    }

    private func categoryChip(title: String, count: Int, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                Text("\(count)")
                    .font(.caption2.monospacedDigit())
                    .opacity(0.8)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? Color.accentColor : Color(.secondarySystemFill), in: Capsule())
            .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}
