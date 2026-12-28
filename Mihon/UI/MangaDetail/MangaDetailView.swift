import SwiftUI

struct MangaDetailView: View {
    let sManga: SManga

    @EnvironmentObject private var database: DatabaseStore
    @ObservedObject private var downloadManager = DownloadManager.shared

    @State private var isLoading = false
    @State private var isDescriptionExpanded = false
    @State private var errorMessage: String?
    @State private var activeChapterToRead: ChapterRecord?
    @State private var alternativeMatches: [(sourceName: String, manga: SManga)] = []
    @State private var isSearchingAlternatives = false
    @State private var didSearchAlternatives = false

    private var uniqueKey: String { sManga.id }
    private var manga: MangaRecord? { database.manga(for: uniqueKey) }
    private var chapters: [ChapterRecord] { database.chapters(for: uniqueKey) }

    var body: some View {
        List {
            headerSection
            actionButtonsSection

            if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                        Button {
                            Task { await searchInOtherSources() }
                        } label: {
                            Label("Найти в других источниках", systemImage: "magnifyingglass")
                                .font(.footnote.weight(.medium))
                        }
                        .disabled(isSearchingAlternatives)
                    }
                }
            }

            if isSearchingAlternatives {
                Section("Поиск в других источниках") {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Тайтл недоступен или нет глав — ищем на других сайтах…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if !alternativeMatches.isEmpty {
                Section("Доступно в других источниках (\(alternativeMatches.count))") {
                    ForEach(alternativeMatches, id: \.manga.id) { item in
                        NavigationLink {
                            MangaDetailView(sManga: item.manga)
                        } label: {
                            HStack(spacing: 12) {
                                MangaCoverView(urlString: item.manga.thumbnailUrl)
                                    .frame(width: 44)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.manga.title)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(2)
                                    Text(item.sourceName)
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }
            } else if didSearchAlternatives && chapters.isEmpty {
                Section("Другие источники") {
                    Text("На других источниках совпадений не найдено.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let statusText = downloadManager.statusText {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text(statusText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let dlError = downloadManager.lastError {
                Section {
                    Text(dlError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if !chapters.isEmpty {
                let downloadedCount = downloadManager.downloadedCount(for: chapters)
                Section(downloadedCount > 0 ? "Главы (\(chapters.count)) • Скачано: \(downloadedCount)" : "Главы (\(chapters.count))") {
                    ForEach(chapters) { chapter in
                        HStack(spacing: 10) {
                            Button {
                                activeChapterToRead = chapter
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(chapter.name)
                                        .font(.subheadline.weight(chapter.isRead ? .regular : .semibold))
                                        .foregroundStyle(chapter.isRead ? .secondary : .primary)
                                        .lineLimit(2)

                                    HStack(spacing: 8) {
                                        if let date = chapter.dateUpload {
                                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                        }
                                        if let scanlator = chapter.scanlator, !scanlator.isEmpty {
                                            Text("• \(scanlator)")
                                        }
                                        if chapter.lastPageRead > 0 && !chapter.isRead {
                                            Text("• Стр. \(chapter.lastPageRead + 1)")
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.borderless)

                            if downloadManager.activeDownloads.contains(chapter.uniqueKey) {
                                let progress = downloadManager.progressByChapter[chapter.uniqueKey] ?? 0
                                HStack(spacing: 4) {
                                    ProgressView()
                                        .controlSize(.small)
                                    if progress > 0 {
                                        Text("\(Int(progress * 100))%")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } else if downloadManager.isChapterDownloaded(chapterKey: chapter.uniqueKey), let manga {
                                Button {
                                    downloadManager.deleteDownloadedChapter(
                                        mangaKey: manga.uniqueKey,
                                        chapterKey: chapter.uniqueKey
                                    )
                                } label: {
                                    Image(systemName: "checkmark.icloud.fill")
                                        .foregroundStyle(.green)
                                        .padding(6)
                                }
                                .buttonStyle(.borderless)
                            } else if let manga {
                                Button {
                                    Task {
                                        await downloadManager.downloadChapter(manga: manga, chapter: chapter)
                                    }
                                } label: {
                                    Image(systemName: "icloud.and.arrow.down")
                                        .font(.body)
                                        .foregroundStyle(Color.accentColor)
                                        .padding(6)
                                }
                                .buttonStyle(.borderless)
                            }

                            if chapter.isRead {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                        .swipeActions(edge: .leading) {
                            if let manga {
                                if downloadManager.isChapterDownloaded(chapterKey: chapter.uniqueKey) {
                                    Button(role: .destructive) {
                                        downloadManager.deleteDownloadedChapter(
                                            mangaKey: manga.uniqueKey,
                                            chapterKey: chapter.uniqueKey
                                        )
                                    } label: {
                                        Label("Удалить", systemImage: "trash")
                                    }
                                } else {
                                    Button {
                                        Task {
                                            await downloadManager.downloadChapter(manga: manga, chapter: chapter)
                                        }
                                    } label: {
                                        Label("Скачать", systemImage: "icloud.and.arrow.down")
                                    }
                                    .tint(.green)
                                }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button {
                                database.toggleChapterRead(uniqueKey: chapter.uniqueKey)
                            } label: {
                                Label(
                                    chapter.isRead ? "Не прочитано" : "Прочитано",
                                    systemImage: chapter.isRead ? "eye.slash" : "checkmark"
                                )
                            }
                            .tint(.blue)
                        }
                    }
                }
            } else if isLoading {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("Загрузка глав…")
                        Spacer()
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(manga?.title ?? sManga.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let manga, !chapters.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            let unread = chapters.filter { !$0.isRead }.reversed()
                            Task {
                                await downloadManager.downloadChapters(manga: manga, chapters: Array(unread))
                            }
                        } label: {
                            Label("Скачать все непрочитанные", systemImage: "icloud.and.arrow.down")
                        }

                        Button {
                            let next5 = Array(chapters.filter { !$0.isRead }.reversed().prefix(5))
                            Task {
                                await downloadManager.downloadChapters(manga: manga, chapters: next5)
                            }
                        } label: {
                            Label("Скачать следующие 5 глав", systemImage: "5.circle")
                        }

                        Divider()

                        Button(role: .destructive) {
                            downloadManager.deleteReadDownloadedChapters(mangaKey: manga.uniqueKey, chapters: chapters)
                        } label: {
                            Label("Удалить прочитанные загрузки", systemImage: "trash")
                        }

                        Button(role: .destructive) {
                            downloadManager.deleteAllDownloadedChapters(mangaKey: manga.uniqueKey)
                        } label: {
                            Label("Удалить все загрузки этой манги", systemImage: "trash.fill")
                        }

                        Divider()

                        Button {
                            database.markAllChapters(mangaUniqueKey: uniqueKey, isRead: true)
                        } label: {
                            Label("Отметить все прочитанными", systemImage: "checkmark.circle")
                        }

                        Button {
                            database.markAllChapters(mangaUniqueKey: uniqueKey, isRead: false)
                        } label: {
                            Label("Сбросить отметки прочитанного", systemImage: "circle")
                        }

                        Divider()

                        Button {
                            Task { await searchInOtherSources() }
                        } label: {
                            Label("Найти в других источниках", systemImage: "globe.badge.chevron.backward")
                        }
                    } label: {
                        Image(systemName: "icloud.and.arrow.down")
                    }
                }
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await refreshFromSource() }
                } label: {
                    if isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(isLoading)
            }
        }
        .fullScreenCover(item: $activeChapterToRead) { chapter in
            if let manga {
                ReaderView(
                    manga: manga,
                    chapters: chapters,
                    initialChapter: chapter
                )
            }
        }
        .alert("Ошибка загрузки", isPresented: Binding(
            get: { downloadManager.lastError != nil },
            set: { if !$0 { downloadManager.lastError = nil } }
        )) {
            Button("ОК", role: .cancel) {
                downloadManager.lastError = nil
            }
        } message: {
            Text(downloadManager.lastError ?? "")
        }
        .task {
            let record = database.getOrCreateManga(from: sManga)
            let existingChapters = database.chapters(for: record.uniqueKey)
            let missingDetails = (record.mangaDescription?.isEmpty ?? true) && record.genres.isEmpty
            if existingChapters.isEmpty || missingDetails {
                await refreshFromSource()
            }
        }
    }

    // MARK: - Subviews

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    MangaCoverView(urlString: manga?.thumbnailUrl ?? sManga.thumbnailUrl)
                        .frame(width: 110)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(manga?.title ?? sManga.title)
                            .font(.headline)

                        if let author = manga?.author ?? sManga.author, !author.isEmpty {
                            Label(author, systemImage: "person")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Label((manga?.status ?? sManga.status).localizedTitle, systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if let source = SourceManager.shared.source(for: sManga.sourceId) {
                            Label(source.name, systemImage: "globe")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                let desc = manga?.mangaDescription ?? sManga.description ?? ""
                if !desc.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(desc)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(isDescriptionExpanded ? nil : 4)
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    isDescriptionExpanded.toggle()
                                }
                            }

                        Button(isDescriptionExpanded ? "Свернуть" : "Развернуть") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isDescriptionExpanded.toggle()
                            }
                        }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.borderless)
                    }
                }

                let genres = manga?.genres ?? sManga.genres
                if !genres.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(genres, id: \.self) { genre in
                                Text(genre)
                                    .font(.caption2)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color(.secondarySystemFill), in: Capsule())
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var actionButtonsSection: some View {
        Section {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Button {
                        database.toggleLibrary(uniqueKey: uniqueKey)
                    } label: {
                        Label(
                            (manga?.inLibrary ?? false) ? "В библиотеке" : "В библиотеку",
                            systemImage: (manga?.inLibrary ?? false) ? "heart.fill" : "heart"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint((manga?.inLibrary ?? false) ? .pink : .accentColor)

                    Button {
                        openNextUnreadChapter()
                    } label: {
                        Label(nextChapterButtonTitle, systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(chapters.isEmpty)
                }

                if let manga, manga.inLibrary {
                    HStack {
                        Label("Категория", systemImage: "folder")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Категория", selection: Binding(
                            get: { manga.libraryCategory },
                            set: { database.setLibraryCategory(uniqueKey: uniqueKey, category: $0) }
                        )) {
                            ForEach(LibraryCategory.allCases) { category in
                                Text(category.title).tag(category)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var nextChapterButtonTitle: String {
        if let hist = database.history.first(where: { $0.mangaUniqueKey == uniqueKey }),
           let ch = chapters.first(where: { $0.url == hist.chapterUrl }),
           !ch.isRead {
            return "Продолжить (стр. \(ch.lastPageRead + 1))"
        }
        if chapters.contains(where: { $0.lastPageRead > 0 && !$0.isRead }) {
            return "Продолжить"
        }
        return "Читать"
    }

    // MARK: - Data Logic

    private func refreshFromSource() async {
        guard let source = SourceManager.shared.source(for: sManga.sourceId) else {
            errorMessage = "Источник «\(sManga.sourceId)» не найден."
            await searchInOtherSources()
            return
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let updatedDetails = try await source.fetchMangaDetails(sManga)
            database.updateManga(uniqueKey: uniqueKey, from: updatedDetails)

            let fetchedChapters = try await source.fetchChapterList(sManga)
            database.upsertChapters(mangaUniqueKey: uniqueKey, fetched: fetchedChapters)

            if fetchedChapters.isEmpty && !didSearchAlternatives {
                await searchInOtherSources()
            }
        } catch {
            errorMessage = error.localizedDescription
            if !didSearchAlternatives {
                await searchInOtherSources()
            }
        }
    }

    private func searchInOtherSources() async {
        guard !isSearchingAlternatives else { return }
        let query = (manga?.title ?? sManga.title)
            .replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        isSearchingAlternatives = true
        didSearchAlternatives = true
        defer { isSearchingAlternatives = false }

        let isAdultSource = (sManga.sourceId == "hitomi" || sManga.sourceId == "nhentai")
        let candidateSources = SourceManager.shared.sources.filter { src in
            if src.id == sManga.sourceId || src.id == "local" { return false }
            if !isAdultSource && (src.id == "hitomi" || src.id == "nhentai") { return false }
            return true
        }

        let found: [(sourceName: String, manga: SManga)] = await withTaskGroup(
            of: [(sourceName: String, manga: SManga)].self
        ) { group in
            for src in candidateSources {
                group.addTask {
                    guard let page = try? await src.fetchSearchManga(page: 1, query: query) else {
                        return []
                    }
                    return page.mangas.prefix(2).map { (sourceName: src.name, manga: $0) }
                }
            }
            var collected: [(sourceName: String, manga: SManga)] = []
            for await batch in group {
                collected.append(contentsOf: batch)
            }
            return collected
        }

        alternativeMatches = found
    }

    private func openNextUnreadChapter() {
        if let hist = database.history.first(where: { $0.mangaUniqueKey == uniqueKey }),
           let lastChapter = chapters.first(where: { $0.url == hist.chapterUrl }),
           !lastChapter.isRead {
            activeChapterToRead = lastChapter
            return
        }
        if let inProgress = chapters.last(where: { $0.lastPageRead > 0 && !$0.isRead }) {
            activeChapterToRead = inProgress
            return
        }
        if let unread = chapters.last(where: { !$0.isRead }) {
            activeChapterToRead = unread
        } else {
            activeChapterToRead = chapters.last
        }
    }
}
