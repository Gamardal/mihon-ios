import Foundation
import SwiftUI

struct MangaRecord: Identifiable, Codable, Hashable {
    var id: String { uniqueKey }
    let uniqueKey: String
    var sourceId: String
    var url: String
    var title: String
    var author: String?
    var artist: String?
    var mangaDescription: String?
    var genres: [String]
    var statusRaw: Int
    var thumbnailUrl: String?
    var inLibrary: Bool
    var dateAdded: Date
    var lastUpdated: Date
    var preferredReadingModeRaw: String?
    var libraryCategoryRaw: String?
    var importedChapterProgress: Double?

    var libraryCategory: LibraryCategory {
        get { libraryCategoryRaw.flatMap(LibraryCategory.init) ?? .reading }
        set { libraryCategoryRaw = newValue.rawValue }
    }

    var status: MangaStatus {
        get { MangaStatus(rawValue: statusRaw) ?? .unknown }
        set { statusRaw = newValue.rawValue }
    }

    init(
        sourceId: String,
        url: String,
        title: String,
        author: String? = nil,
        artist: String? = nil,
        mangaDescription: String? = nil,
        genres: [String] = [],
        status: MangaStatus = .unknown,
        thumbnailUrl: String? = nil,
        inLibrary: Bool = false
    ) {
        self.uniqueKey = "\(sourceId)::\(url)"
        self.sourceId = sourceId
        self.url = url
        self.title = title
        self.author = author
        self.artist = artist
        self.mangaDescription = mangaDescription
        self.genres = genres
        self.statusRaw = status.rawValue
        self.thumbnailUrl = thumbnailUrl
        self.inLibrary = inLibrary
        self.dateAdded = Date()
        self.lastUpdated = Date()
    }

    func toSManga() -> SManga {
        SManga(
            sourceId: sourceId,
            url: url,
            title: title,
            author: author,
            artist: artist,
            description: mangaDescription,
            genres: genres,
            status: status,
            thumbnailUrl: thumbnailUrl
        )
    }

    mutating func update(from sManga: SManga) {
        title = sManga.title
        author = sManga.author ?? author
        artist = sManga.artist ?? artist
        mangaDescription = sManga.description ?? mangaDescription
        if !sManga.genres.isEmpty {
            genres = sManga.genres
        }
        if sManga.status != .unknown {
            status = sManga.status
        }
        thumbnailUrl = sManga.thumbnailUrl ?? thumbnailUrl
        lastUpdated = Date()
    }
}

struct ChapterRecord: Identifiable, Codable, Hashable {
    var id: String { uniqueKey }
    let uniqueKey: String
    let mangaUniqueKey: String
    var url: String
    var name: String
    var chapterNumber: Double
    var dateUpload: Date?
    var scanlator: String?
    var isRead: Bool
    var isBookmarked: Bool
    var lastPageRead: Int
    var sourceOrder: Int

    init(
        mangaKey: String,
        url: String,
        name: String,
        chapterNumber: Double,
        dateUpload: Date? = nil,
        scanlator: String? = nil,
        sourceOrder: Int = 0
    ) {
        self.uniqueKey = "\(mangaKey)::\(url)"
        self.mangaUniqueKey = mangaKey
        self.url = url
        self.name = name
        self.chapterNumber = chapterNumber
        self.dateUpload = dateUpload
        self.scanlator = scanlator
        self.isRead = false
        self.isBookmarked = false
        self.lastPageRead = 0
        self.sourceOrder = sourceOrder
    }
}

struct ReadingHistoryRecord: Identifiable, Codable, Hashable {
    var id: String { mangaUniqueKey }
    let mangaUniqueKey: String
    var mangaTitle: String
    var mangaThumbnailUrl: String?
    var sourceId: String
    var mangaUrl: String
    var chapterUrl: String
    var chapterName: String
    var lastPageRead: Int
    var lastReadAt: Date
}

struct InstalledPluginRecord: Identifiable, Codable, Hashable {
    var id: String { pluginId }
    let pluginId: String
    var name: String
    var lang: String
    var version: String
    var scriptCode: String
    var isEnabled: Bool
    var installedAt: Date
}

private struct PersistedDatabase: Codable {
    var mangas: [MangaRecord] = []
    var chapters: [ChapterRecord] = []
    var history: [ReadingHistoryRecord] = []
    var plugins: [InstalledPluginRecord] = []
}

@MainActor
final class DatabaseStore: ObservableObject {
    @Published private(set) var mangas: [MangaRecord] = []
    @Published private(set) var chapters: [ChapterRecord] = []
    @Published private(set) var history: [ReadingHistoryRecord] = []
    @Published private(set) var plugins: [InstalledPluginRecord] = []

    private let fileURL: URL
    private let saveQueue = DispatchQueue(label: "app.mihon.ios.db.save", qos: .utility)

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("Mihon", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        self.fileURL = dir.appendingPathComponent("database.json")
        load()
    }

    // MARK: - Queries

    var libraryMangas: [MangaRecord] {
        mangas
            .filter { $0.inLibrary }
            .sorted { $0.dateAdded > $1.dateAdded }
    }

    func manga(for uniqueKey: String) -> MangaRecord? {
        mangas.first { $0.uniqueKey == uniqueKey }
    }

    func chapters(for mangaUniqueKey: String) -> [ChapterRecord] {
        chapters
            .filter { $0.mangaUniqueKey == mangaUniqueKey }
            .sorted { lhs, rhs in
                if lhs.chapterNumber != rhs.chapterNumber {
                    return lhs.chapterNumber > rhs.chapterNumber
                }
                return lhs.sourceOrder < rhs.sourceOrder
            }
    }

    func unreadCount(for mangaUniqueKey: String) -> Int {
        chapters.filter { $0.mangaUniqueKey == mangaUniqueKey && !$0.isRead }.count
    }

    // MARK: - Mutations

    @discardableResult
    func getOrCreateManga(from sManga: SManga) -> MangaRecord {
        let key = sManga.id
        if let existing = manga(for: key) {
            return existing
        }
        let record = MangaRecord(
            sourceId: sManga.sourceId,
            url: sManga.url,
            title: sManga.title,
            author: sManga.author,
            artist: sManga.artist,
            mangaDescription: sManga.description,
            genres: sManga.genres,
            status: sManga.status,
            thumbnailUrl: sManga.thumbnailUrl,
            inLibrary: false
        )
        mangas.append(record)
        save()
        return record
    }

    func updateManga(uniqueKey: String, from sManga: SManga) {
        guard let idx = mangas.firstIndex(where: { $0.uniqueKey == uniqueKey }) else { return }
        mangas[idx].update(from: sManga)
        save()
    }

    func toggleLibrary(uniqueKey: String) {
        guard let idx = mangas.firstIndex(where: { $0.uniqueKey == uniqueKey }) else { return }
        mangas[idx].inLibrary.toggle()
        if mangas[idx].inLibrary {
            mangas[idx].dateAdded = Date()
        }
        save()
    }

    func setLibraryCategory(uniqueKey: String, category: LibraryCategory) {
        guard let idx = mangas.firstIndex(where: { $0.uniqueKey == uniqueKey }) else { return }
        mangas[idx].libraryCategory = category
        save()
    }

    @discardableResult
    func importToLibrary(_ items: [(manga: SManga, category: LibraryCategory, progressChapter: Double?)]) -> Int {
        var addedCount = 0
        for entry in items {
            let sManga = entry.manga
            let key = sManga.id
            if let idx = mangas.firstIndex(where: { $0.uniqueKey == key }) {
                mangas[idx].libraryCategory = entry.category
                if let prog = entry.progressChapter, prog > 0 {
                    mangas[idx].importedChapterProgress = prog
                }
                if !mangas[idx].inLibrary {
                    mangas[idx].inLibrary = true
                    mangas[idx].dateAdded = Date()
                    addedCount += 1
                }
            } else {
                var record = MangaRecord(
                    sourceId: sManga.sourceId,
                    url: sManga.url,
                    title: sManga.title,
                    author: sManga.author,
                    artist: sManga.artist,
                    mangaDescription: sManga.description,
                    genres: sManga.genres,
                    status: sManga.status,
                    thumbnailUrl: sManga.thumbnailUrl,
                    inLibrary: true
                )
                record.libraryCategory = entry.category
                if let prog = entry.progressChapter, prog > 0 {
                    record.importedChapterProgress = prog
                }
                record.dateAdded = Date()
                mangas.append(record)
                addedCount += 1
            }
        }
        save()
        return addedCount
    }

    func setPreferredReadingMode(uniqueKey: String, mode: ReadingMode) {
        guard let idx = mangas.firstIndex(where: { $0.uniqueKey == uniqueKey }) else { return }
        mangas[idx].preferredReadingModeRaw = mode.rawValue
        save()
    }

    @discardableResult
    func upsertChapters(mangaUniqueKey: String, fetched: [SChapter]) -> [SChapter] {
        var existingByUrl: [String: Int] = [:]
        for (idx, ch) in chapters.enumerated() where ch.mangaUniqueKey == mangaUniqueKey {
            existingByUrl[ch.url] = idx
        }

        let hadExistingChapters = !existingByUrl.isEmpty
        let importedProgress = manga(for: mangaUniqueKey)?.importedChapterProgress
        var newlyAdded: [SChapter] = []

        for (order, ch) in fetched.enumerated() {
            if let existingIdx = existingByUrl[ch.url] {
                chapters[existingIdx].name = ch.name
                chapters[existingIdx].chapterNumber = ch.chapterNumber
                chapters[existingIdx].dateUpload = ch.dateUpload
                chapters[existingIdx].scanlator = ch.scanlator
                chapters[existingIdx].sourceOrder = order
                if let importedProgress, ch.chapterNumber > 0 && ch.chapterNumber <= importedProgress {
                    chapters[existingIdx].isRead = true
                }
            } else {
                var record = ChapterRecord(
                    mangaKey: mangaUniqueKey,
                    url: ch.url,
                    name: ch.name,
                    chapterNumber: ch.chapterNumber,
                    dateUpload: ch.dateUpload,
                    scanlator: ch.scanlator,
                    sourceOrder: order
                )
                if let importedProgress, ch.chapterNumber > 0 && ch.chapterNumber <= importedProgress {
                    record.isRead = true
                }
                chapters.append(record)
                existingByUrl[ch.url] = chapters.count - 1
                if hadExistingChapters {
                    newlyAdded.append(ch)
                }
            }
        }

        if let mangaIdx = mangas.firstIndex(where: { $0.uniqueKey == mangaUniqueKey }) {
            mangas[mangaIdx].lastUpdated = Date()
            if importedProgress != nil && !fetched.isEmpty {
                mangas[mangaIdx].importedChapterProgress = nil
            }
        }
        save()
        return newlyAdded
    }

    func toggleChapterRead(uniqueKey: String) {
        guard let idx = chapters.firstIndex(where: { $0.uniqueKey == uniqueKey }) else { return }
        chapters[idx].isRead.toggle()
        save()
    }

    func markAllChapters(mangaUniqueKey: String, isRead: Bool) {
        for idx in chapters.indices where chapters[idx].mangaUniqueKey == mangaUniqueKey {
            chapters[idx].isRead = isRead
        }
        save()
    }

    func updateReadingProgress(
        manga: MangaRecord,
        chapter: ChapterRecord,
        pageIndex: Int,
        totalPages: Int
    ) {
        if let chIdx = chapters.firstIndex(where: { $0.uniqueKey == chapter.uniqueKey }) {
            chapters[chIdx].lastPageRead = pageIndex
            if totalPages > 0 && pageIndex >= totalPages - 1 {
                chapters[chIdx].isRead = true
            }
        }

        if let hIdx = history.firstIndex(where: { $0.mangaUniqueKey == manga.uniqueKey }) {
            history[hIdx].chapterUrl = chapter.url
            history[hIdx].chapterName = chapter.name
            history[hIdx].lastPageRead = pageIndex
            history[hIdx].lastReadAt = Date()
        } else {
            history.append(
                ReadingHistoryRecord(
                    mangaUniqueKey: manga.uniqueKey,
                    mangaTitle: manga.title,
                    mangaThumbnailUrl: manga.thumbnailUrl,
                    sourceId: manga.sourceId,
                    mangaUrl: manga.url,
                    chapterUrl: chapter.url,
                    chapterName: chapter.name,
                    lastPageRead: pageIndex,
                    lastReadAt: Date()
                )
            )
        }
        save()
    }

    func deleteHistory(at offsets: IndexSet, sortedHistory: [ReadingHistoryRecord]) {
        let keysToDelete = Set(offsets.map { sortedHistory[$0].mangaUniqueKey })
        history.removeAll { keysToDelete.contains($0.mangaUniqueKey) }
        save()
    }

    func clearHistory() {
        history.removeAll()
        save()
    }

    // MARK: - Plugins

    func addPlugin(_ plugin: InstalledPluginRecord) {
        if let idx = plugins.firstIndex(where: { $0.pluginId == plugin.pluginId }) {
            plugins[idx] = plugin
        } else {
            plugins.append(plugin)
        }
        save()
    }

    func setPluginEnabled(pluginId: String, isEnabled: Bool) {
        guard let idx = plugins.firstIndex(where: { $0.pluginId == pluginId }) else { return }
        plugins[idx].isEnabled = isEnabled
        save()
    }

    func deletePlugins(at offsets: IndexSet) {
        plugins.remove(atOffsets: offsets)
        save()
    }

    // MARK: - Persistence

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(PersistedDatabase.self, from: data) else {
            return
        }
        self.mangas = decoded.mangas
        self.chapters = decoded.chapters
        self.history = decoded.history
        self.plugins = decoded.plugins
    }

    private func save() {
        let snapshot = PersistedDatabase(
            mangas: mangas,
            chapters: chapters,
            history: history,
            plugins: plugins
        )
        let targetURL = fileURL
        saveQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: targetURL, options: .atomic)
            }
        }
    }
}
