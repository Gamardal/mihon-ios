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
    @State private var webtoonJumpTarget: Int? = nil
    @State private var isLoading = true
    @State private var isRestoringPosition = false
    @State private var errorMessage: String?
    @State private var showHUD = true
    @State private var readingMode: ReadingMode = .rightToLeft
    @State private var saveTask: Task<Void, Never>?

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
                ReaderPageImageView(
                    page: page,
                    isWebtoon: false,
                    onSingleTap: toggleHUD
                )
                .tag(page.index)
                .environment(\.layoutDirection, .leftToRight)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
        .onChange(of: currentPageIndex) { newIndex in
            scheduleProgressSave()
            Task { await ImageCache.shared.prefetch(pages: pages, around: newIndex) }
        }
    }

    private var webtoonReader: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(pages) { page in
                        ReaderPageImageView(
                            page: page,
                            isWebtoon: true,
                            onSingleTap: toggleHUD
                        )
                        .id(page.index)
                        .onAppear {
                            guard !isRestoringPosition else { return }
                            currentPageIndex = page.index
                            scheduleProgressSave()
                            Task { await ImageCache.shared.prefetch(pages: pages, around: page.index) }
                        }
                    }
                }
            }
            .onAppear {
                restoreWebtoonScroll(using: proxy)
            }
            .onChange(of: currentChapter.uniqueKey) { _ in
                restoreWebtoonScroll(using: proxy)
            }
            .onChange(of: webtoonJumpTarget) { target in
                guard let target, target >= 0, target < pages.count else { return }
                isRestoringPosition = true
                proxy.scrollTo(target, anchor: .top)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    isRestoringPosition = false
                    webtoonJumpTarget = nil
                }
            }
        }
    }

    private func toggleHUD() {
        withAnimation(.easeInOut(duration: 0.2)) {
            showHUD.toggle()
        }
    }

    private func restoreWebtoonScroll(using proxy: ScrollViewProxy) {
        let target = currentPageIndex
        guard target >= 0, target < pages.count else { return }
        if target == 0 {
            proxy.scrollTo(0, anchor: .top)
            return
        }
        isRestoringPosition = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            proxy.scrollTo(target, anchor: .top)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                isRestoringPosition = false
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
                    Picker("Режим чтения", selection: Binding(
                        get: { readingMode },
                        set: { newMode in
                            readingMode = newMode
                            database.setPreferredReadingMode(uniqueKey: manga.uniqueKey, mode: newMode)
                        }
                    )) {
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
                                    set: { newValue in
                                        let idx = Int(newValue.rounded())
                                        currentPageIndex = idx
                                        if readingMode == .webtoon {
                                            webtoonJumpTarget = idx
                                        }
                                        scheduleProgressSave()
                                    }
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
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        if let localPages = DownloadManager.shared.downloadedPages(
            mangaKey: manga.uniqueKey,
            chapterKey: currentChapter.uniqueKey
        ) {
            let dbChapter = database.chapters(for: manga.uniqueKey)
                .first(where: { $0.uniqueKey == currentChapter.uniqueKey })
            let isAlreadyRead = dbChapter?.isRead ?? currentChapter.isRead
            let latestSavedPage = dbChapter?.lastPageRead ?? currentChapter.lastPageRead
            let savedPage = isAlreadyRead ? 0 : latestSavedPage
            currentPageIndex = min(max(0, savedPage), max(0, localPages.count - 1))
            pages = localPages
            await ImageCache.shared.prefetch(pages: localPages, around: currentPageIndex)
            saveProgress()
            return
        }

        guard let source = SourceManager.shared.source(for: manga.sourceId) else {
            errorMessage = "Источник «\(manga.sourceId)» не найден."
            return
        }

        do {
            let sChapter = SChapter(
                url: currentChapter.url,
                name: currentChapter.name,
                chapterNumber: currentChapter.chapterNumber,
                dateUpload: currentChapter.dateUpload,
                scanlator: currentChapter.scanlator
            )
            let fetched = try await source.fetchPageList(sChapter)
            let dbChapter = database.chapters(for: manga.uniqueKey)
                .first(where: { $0.uniqueKey == currentChapter.uniqueKey })
            let isAlreadyRead = dbChapter?.isRead ?? currentChapter.isRead
            let latestSavedPage = dbChapter?.lastPageRead ?? currentChapter.lastPageRead
            let savedPage = isAlreadyRead ? 0 : latestSavedPage
            currentPageIndex = min(max(0, savedPage), max(0, fetched.count - 1))
            pages = fetched
            await ImageCache.shared.prefetch(pages: fetched, around: currentPageIndex)
            saveProgress()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func switchChapter(to target: ChapterRecord) {
        saveProgress()
        currentChapter = target
    }

    private func scheduleProgressSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            saveProgress()
        }
    }

    private func saveProgress() {
        saveTask?.cancel()
        guard !pages.isEmpty, !isRestoringPosition else { return }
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
    let onSingleTap: () -> Void

    @State private var uiImage: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let uiImage {
                if isWebtoon {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .onTapGesture {
                            onSingleTap()
                        }
                } else {
                    ZoomablePageView(image: uiImage, onSingleTap: onSingleTap)
                }
            } else if failed {
                VStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundStyle(.gray)
                    Text("Не удалось загрузить стр. \(page.index + 1)")
                        .font(.caption)
                        .foregroundStyle(.gray)
                    Button("Повторить") {
                        failed = false
                        Task { await loadImage() }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 300)
                .onTapGesture {
                    onSingleTap()
                }
            } else {
                ZStack {
                    Color.black
                    ProgressView()
                        .tint(.white)
                }
                .frame(maxWidth: .infinity)
                .modifier(WebtoonPlaceholderAspectModifier(aspectRatio: isWebtoon ? page.aspectRatio : nil))
                .onTapGesture {
                    onSingleTap()
                }
            }
        }
        .onAppear {
            if uiImage == nil {
                uiImage = ImageCache.shared.cachedImageSync(for: page.imageUrl)
            }
        }
        .task(id: page.imageUrl) {
            await loadImage()
        }
    }

    private func loadImage() async {
        failed = false
        if let cached = ImageCache.shared.cachedImageSync(for: page.imageUrl) {
            uiImage = cached
            return
        }
        uiImage = nil
        if let loaded = await ImageCache.shared.loadImage(urlString: page.imageUrl, headers: page.headers) {
            uiImage = loaded
        } else {
            failed = true
        }
    }
}

private struct ZoomablePageView: UIViewRepresentable {
    let image: UIImage
    let onSingleTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSingleTap: onSingleTap)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 4.0
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .black

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])

        context.coordinator.imageView = imageView
        context.coordinator.scrollView = scrollView

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.onSingleTap = onSingleTap
        if context.coordinator.imageView?.image !== image {
            context.coordinator.imageView?.image = image
            scrollView.setZoomScale(1.0, animated: false)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var onSingleTap: () -> Void
        weak var imageView: UIImageView?
        weak var scrollView: UIScrollView?

        init(onSingleTap: @escaping () -> Void) {
            self.onSingleTap = onSingleTap
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        @objc func handleSingleTap() {
            onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > 1.05 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = scrollView.bounds.size
                let targetScale: CGFloat = 2.2
                let w = size.width / targetScale
                let h = size.height / targetScale
                let rect = CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h)
                scrollView.zoom(to: rect, animated: true)
            }
        }
    }
}

private struct WebtoonPlaceholderAspectModifier: ViewModifier {
    let aspectRatio: CGFloat?

    func body(content: Content) -> some View {
        if let aspectRatio {
            content.aspectRatio(aspectRatio, contentMode: .fit)
        } else {
            content.frame(minHeight: 420)
        }
    }
}
