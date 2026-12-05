import SwiftUI
import UIKit

struct ReaderView: View {
    let manga: MangaRecord
    let chapters: [ChapterRecord] // отсортированы по убыванию
    @State var currentChapter: ChapterRecord

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var database: DatabaseStore

    @State private var pages: [PageItem] = []
    @State private var currentPageIndex: Int = 0
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showHUD = true
    @State private var readingMode: ReadingMode = .rightToLeft

    init(manga: MangaRecord, chapters: [ChapterRecord], initialChapter: ChapterRecord) {
        self.manga = manga
        self.chapters = chapters
        self._currentChapter = State(initialValue: initialChapter)
    }

    private var currentChapterArrayIndex: Int? {
        chapters.firstIndex(where: { $0.uniqueKey == currentChapter.uniqueKey })
    }

    private var nextChapter: ChapterRecord? {
        guard let idx = currentChapterArrayIndex, idx > 0 else { return nil }
        return chapters[idx - 1]
    }

    private var previousChapter: ChapterRecord? {
        guard let idx = currentChapterArrayIndex, idx + 1 < chapters.count else { return nil }
        return chapters[idx + 1]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if isLoading {
                ProgressView("Загрузка страниц…")
                    .tint(.white)
                    .foregroundStyle(.white)
            } else if let errorMessage {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundStyle(.yellow)
                    Text(errorMessage)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                    HStack(spacing: 12) {
                        Button("Закрыть") { dismiss() }
                            .buttonStyle(.bordered)
                        Button("Повторить") {
                            Task { await loadPages() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else if pages.isEmpty {
                VStack(spacing: 12) {
                    Text("Страницы не найдены")
                        .foregroundStyle(.white)
                    Button("Закрыть") { dismiss() }
                        .buttonStyle(.bordered)
                }
            } else {
                readerContent
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showHUD.toggle()
                        }
                    }
            }

            if showHUD {
                hudOverlay
            }
        }
        .statusBarHidden(!showHUD)
        .onAppear {
            readingMode = manga.preferredReadingModeRaw.flatMap(ReadingMode.init) ?? appState.defaultReadingMode
            if appState.keepScreenOnInReader {
                UIApplication.shared.isIdleTimerDisabled = true
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            saveProgress()
        }
        .task(id: currentChapter.uniqueKey) {
            await loadPages()
        }
    }

    // MARK: - Reader Content

    @ViewBuilder
    private var readerContent: some View {
        switch readingMode {
        case .leftToRight:
            pagedReader(isRTL: false)
        case .rightToLeft:
            pagedReader(isRTL: true)
        case .webtoon:
            webtoonReader
        }
    }

    private func pagedReader(isRTL: Bool) -> some View {
        TabView(selection: $currentPageIndex) {
            ForEach(pages) { page in
                ReaderPageImageView(page: page, isWebtoon: false)
                    .tag(page.index)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
        .onChange(of: currentPageIndex) { _ in
            saveProgress()
        }
    }

    private var webtoonReader: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(pages) { page in
                        ReaderPageImageView(page: page, isWebtoon: true)
                            .id(page.index)
                            .onAppear {
                                currentPageIndex = page.index
                                saveProgress()
                            }
                    }
                }
            }
            .onAppear {
                if currentPageIndex > 0 && currentPageIndex < pages.count {
                    proxy.scrollTo(currentPageIndex, anchor: .top)
                }
            }
        }
    }

    // MARK: - HUD Overlay

    private var hudOverlay: some View {
        VStack {
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(manga.title)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Text(currentChapter.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Menu {
                    Picker("Режим чтения", selection: $readingMode) {
                        ForEach(ReadingMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                } label: {
                    Image(systemName: "gearshape")
                        .font(.headline)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .onChange(of: readingMode) { newMode in
                    database.setPreferredReadingMode(uniqueKey: manga.uniqueKey, mode: newMode)
                }
            }
            .padding()
            .background(.ultraThinMaterial)

            Spacer()

            if !pages.isEmpty {
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        Button {
                            if let prev = previousChapter {
                                switchChapter(to: prev)
                            }
                        } label: {
                            Image(systemName: "backward.end.fill")
                                .padding(8)
                        }
                        .disabled(previousChapter == nil)

                        Text("\(currentPageIndex + 1) / \(pages.count)")
                            .font(.caption.monospacedDigit())
                            .frame(minWidth: 56)

                        if pages.count > 1 {
                            Slider(
                                value: Binding(
                                    get: { Double(currentPageIndex) },
                                    set: { currentPageIndex = Int($0.rounded()) }
                                ),
                                in: 0...Double(pages.count - 1),
                                step: 1
                            )
                        } else {
                            Spacer()
                        }

                        Button {
                            if let next = nextChapter {
                                switchChapter(to: next)
                            }
                        } label: {
                            Image(systemName: "forward.end.fill")
                                .padding(8)
                        }
                        .disabled(nextChapter == nil)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial)
            }
        }
        .foregroundStyle(.white)
        .transition(.opacity)
    }

    // MARK: - Loading & Progress

    private func loadPages() async {
        guard let source = SourceManager.shared.source(for: manga.sourceId) else {
            errorMessage = "Источник «\(manga.sourceId)» не найден."
            isLoading = false
            return
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let sChapter = SChapter(
                url: currentChapter.url,
                name: currentChapter.name,
                chapterNumber: currentChapter.chapterNumber,
                dateUpload: currentChapter.dateUpload,
                scanlator: currentChapter.scanlator
            )
            let fetched = try await source.fetchPageList(sChapter)
            pages = fetched
            let savedPage = currentChapter.isRead ? 0 : currentChapter.lastPageRead
            currentPageIndex = min(max(0, savedPage), max(0, fetched.count - 1))
            saveProgress()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func switchChapter(to target: ChapterRecord) {
        saveProgress()
        currentChapter = target
    }

    private func saveProgress() {
        guard !pages.isEmpty else { return }
        database.updateReadingProgress(
            manga: manga,
            chapter: currentChapter,
            pageIndex: currentPageIndex,
            totalPages: pages.count
        )
    }
}

struct ReaderPageImageView: View {
    let page: PageItem
    let isWebtoon: Bool

    @State private var uiImage: UIImage?
    @State private var failed = false
    @State private var scale: CGFloat = 1.0

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(isWebtoon ? 1.0 : scale)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                guard !isWebtoon else { return }
                                scale = min(max(1.0, value), 4.0)
                            }
                    )
                    .onTapGesture(count: 2) {
                        guard !isWebtoon else { return }
                        withAnimation {
                            scale = scale > 1.0 ? 1.0 : 2.0
                        }
                    }
            } else if failed {
                VStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundStyle(.gray)
                    Text("Не удалось загрузить стр. \(page.index + 1)")
                        .font(.caption)
                        .foregroundStyle(.gray)
                }
                .frame(maxWidth: .infinity, minHeight: 300)
            } else {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, minHeight: isWebtoon ? 320 : 200)
            }
        }
        .task(id: page.imageUrl) {
            await loadImage()
        }
    }

    private func loadImage() async {
        guard let url = URL(string: page.imageUrl) else {
            failed = true
            return
        }

        if url.isFileURL {
            uiImage = UIImage(contentsOfFile: url.path)
            failed = (uiImage == nil)
            return
        }

        var request = URLRequest(url: url)
        page.headers.forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            if let decoded = UIImage(data: data) {
                uiImage = decoded
            } else {
                failed = true
            }
        } catch {
            failed = true
        }
    }
}
