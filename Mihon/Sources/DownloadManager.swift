import Foundation
import SwiftUI
import UIKit
import CryptoKit

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var activeDownloads: Set<String> = []
    @Published private(set) var progressByChapter: [String: Double] = [:]
    @Published private(set) var downloadedChapterKeys: Set<String> = []
    @Published private(set) var formattedTotalSize: String = "0 Б"
    @Published private(set) var statusText: String?
    @Published var lastError: String?

    private let fileManager = FileManager.default
    nonisolated private let session: URLSession
    private let sslDelegate = DownloadSSLDelegate()
    private var cancelledMangaKeys: Set<String> = []

    nonisolated private let allowedExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif"]

    private var downloadsRootURL: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("Mihon/Downloads", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        self.session = URLSession(configuration: config, delegate: sslDelegate, delegateQueue: nil)
        scanDownloadedChapters()
    }

    func chapterDirectoryURL(mangaKey: String, chapterKey: String) -> URL {
        let hashedDir = downloadsRootURL
            .appendingPathComponent(hashedName(mangaKey), isDirectory: true)
            .appendingPathComponent(hashedName(chapterKey), isDirectory: true)
        if fileManager.fileExists(atPath: hashedDir.path) {
            return hashedDir
        }
        let legacyDir = downloadsRootURL
            .appendingPathComponent(legacySafeName(mangaKey), isDirectory: true)
            .appendingPathComponent(legacySafeName(chapterKey), isDirectory: true)
        if fileManager.fileExists(atPath: legacyDir.path) {
            return legacyDir
        }
        return hashedDir
    }

    func isChapterDownloaded(chapterKey: String) -> Bool {
        downloadedChapterKeys.contains(chapterKey)
    }

    func downloadedPages(mangaKey: String, chapterKey: String) -> [PageItem]? {
        let dir = chapterDirectoryURL(mangaKey: mangaKey, chapterKey: chapterKey)
        guard fileManager.fileExists(atPath: dir.path),
              let files = try? fileManager.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
              ) else {
            return nil
        }

        let imageFiles = files
            .filter { allowedExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        guard !imageFiles.isEmpty else { return nil }
        return imageFiles.enumerated().map { index, url in
            PageItem(index: index, imageUrl: url.absoluteString)
        }
    }

    func downloadChapter(manga: MangaRecord, chapter: ChapterRecord) async {
        let key = chapter.uniqueKey
        guard !activeDownloads.contains(key) else { return }
        guard let source = SourceManager.shared.source(for: manga.sourceId) else {
            lastError = "Источник «\(manga.sourceId)» не найден."
            return
        }

        activeDownloads.insert(key)
        progressByChapter[key] = 0
        lastError = nil
        statusText = "Подготовка: \(chapter.name)…"
        defer {
            activeDownloads.remove(key)
            progressByChapter.removeValue(forKey: key)
            if activeDownloads.isEmpty {
                statusText = nil
            }
        }

        do {
            let sChapter = SChapter(
                url: chapter.url,
                name: chapter.name,
                chapterNumber: chapter.chapterNumber,
                dateUpload: chapter.dateUpload,
                scanlator: chapter.scanlator
            )
            let pages = try await source.fetchPageList(sChapter)
            guard !pages.isEmpty else {
                lastError = "Не найдены страницы для «\(chapter.name)»"
                return
            }

            let dir = chapterDirectoryURL(mangaKey: manga.uniqueKey, chapterKey: key)
            if fileManager.fileExists(atPath: dir.path) {
                try? fileManager.removeItem(at: dir)
            }
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

            let markerFile = dir.appendingPathComponent("chapter_key.txt")
            try? key.data(using: .utf8)?.write(to: markerFile)

            let total = pages.count
            var savedCount = 0
            var firstPageError: String?

            let batchSize = 4
            var offset = 0
            while offset < total {
                if cancelledMangaKeys.contains(manga.uniqueKey) {
                    try? fileManager.removeItem(at: dir)
                    return
                }
                let end = min(offset + batchSize, total)
                let slice = Array(pages[offset..<end])

                await withTaskGroup(of: (Int, Result<(Data, String), Error>).self) { group in
                    for page in slice {
                        group.addTask {
                            do {
                                let (data, ext) = try await self.fetchPageData(page: page)
                                return (page.index, .success((data, ext)))
                            } catch {
                                return (page.index, .failure(error))
                            }
                        }
                    }

                    for await (index, result) in group {
                        switch result {
                        case .success(let (data, ext)):
                            let fileName = String(format: "%04d.%@", index, ext)
                            let destURL = dir.appendingPathComponent(fileName)
                            if (try? data.write(to: destURL, options: .atomic)) != nil {
                                savedCount += 1
                            }
                        case .failure(let error):
                            if firstPageError == nil {
                                firstPageError = error.localizedDescription
                            }
                        }
                        progressByChapter[key] = Double(savedCount) / Double(total)
                        statusText = "\(chapter.name): \(savedCount) / \(total) стр."
                    }
                }

                offset = end
            }

            if cancelledMangaKeys.contains(manga.uniqueKey) {
                try? fileManager.removeItem(at: dir)
                return
            }

            if savedCount == total {
                downloadedChapterKeys.insert(key)
                refreshTotalSize()
            } else {
                try? fileManager.removeItem(at: dir)
                lastError = "Не удалось скачать «\(chapter.name)» (\(savedCount)/\(total) стр.): \(firstPageError ?? "неизвестная ошибка")"
            }
        } catch {
            lastError = "Ошибка скачивания «\(chapter.name)»: \(error.localizedDescription)"
            let dir = chapterDirectoryURL(mangaKey: manga.uniqueKey, chapterKey: key)
            try? fileManager.removeItem(at: dir)
        }
    }

    nonisolated private func fetchPageData(page: PageItem) async throws -> (Data, String) {
        let resolvedURL = URL(string: page.imageUrl)
            ?? page.imageUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
        guard let url = resolvedURL else {
            throw SourceError.decodingError("Некорректный URL страницы: \(page.imageUrl)")
        }

        let rawExt = url.pathExtension.lowercased()
        let ext = allowedExtensions.contains(rawExt) ? rawExt : "jpg"

        if url.isFileURL {
            let data = try Data(contentsOf: url)
            return (data, ext)
        }

        var lastErr: Error = SourceError.invalidURL
        for attempt in 0..<2 {
            do {
                var request = URLRequest(url: url, timeoutInterval: 30)
                page.headers.forEach { k, v in request.setValue(v, forHTTPHeaderField: k) }
                let (data, response) = try await self.session.data(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw SourceError.decodingError("HTTP \(http.statusCode) на стр. \(page.index + 1)")
                }
                guard UIImage(data: data) != nil else {
                    throw SourceError.decodingError("Ответ сервера не является картинкой (стр. \(page.index + 1))")
                }
                return (data, ext)
            } catch {
                lastErr = error
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
            }
        }
        throw lastErr
    }

    func downloadChapters(manga: MangaRecord, chapters: [ChapterRecord]) async {
        cancelledMangaKeys.remove(manga.uniqueKey)
        for ch in chapters where !isChapterDownloaded(chapterKey: ch.uniqueKey) {
            if cancelledMangaKeys.contains(manga.uniqueKey) { break }
            await downloadChapter(manga: manga, chapter: ch)
        }
    }

    func deleteDownloadedChapter(mangaKey: String, chapterKey: String) {
        let dir = chapterDirectoryURL(mangaKey: mangaKey, chapterKey: chapterKey)
        try? fileManager.removeItem(at: dir)
        downloadedChapterKeys.remove(chapterKey)
    }

    func deleteReadDownloadedChapters(mangaKey: String, chapters: [ChapterRecord]) {
        for ch in chapters where ch.isRead && isChapterDownloaded(chapterKey: ch.uniqueKey) {
            deleteDownloadedChapter(mangaKey: mangaKey, chapterKey: ch.uniqueKey)
        }
    }

    func deleteAllDownloadedChapters(mangaKey: String) {
        cancelledMangaKeys.insert(mangaKey)
        let hashedDir = downloadsRootURL.appendingPathComponent(hashedName(mangaKey), isDirectory: true)
        let legacyDir = downloadsRootURL.appendingPathComponent(legacySafeName(mangaKey), isDirectory: true)
        try? fileManager.removeItem(at: hashedDir)
        try? fileManager.removeItem(at: legacyDir)
        scanDownloadedChapters()
        refreshTotalSize()
    }

    func downloadedCount(for chapters: [ChapterRecord]) -> Int {
        chapters.filter { isChapterDownloaded(chapterKey: $0.uniqueKey) }.count
    }

    func clearAllDownloads() {
        try? fileManager.removeItem(at: downloadsRootURL)
        try? fileManager.createDirectory(at: downloadsRootURL, withIntermediateDirectories: true)
        downloadedChapterKeys.removeAll()
        progressByChapter.removeAll()
        formattedTotalSize = "0 Б"
        statusText = nil
        lastError = nil
    }

    func refreshTotalSize() {
        let rootURL = downloadsRootURL
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            var totalBytes: Int64 = 0
            if let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.fileSizeKey],
                options: []
            ) {
                for case let fileURL as URL in enumerator {
                    if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        totalBytes += Int64(size)
                    }
                }
            }
            let formatted = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            await MainActor.run {
                self.formattedTotalSize = formatted
            }
        }
    }

    private func scanDownloadedChapters() {
        var found = Set<String>()
        // Не пропускаем скрытые файлы (.chapter_key), чтобы найти и ранее скачанные главы!
        guard let enumerator = fileManager.enumerator(
            at: downloadsRootURL,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return
        }

        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent
            if name == ".chapter_key" || name == "chapter_key.txt" {
                if let data = try? Data(contentsOf: fileURL),
                   let key = String(data: data, encoding: .utf8) {
                    let dir = fileURL.deletingLastPathComponent()
                    let files = (try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
                    let hasImages = files.contains { allowedExtensions.contains($0.pathExtension.lowercased()) }
                    if hasImages {
                        found.insert(key)
                    }
                }
            }
        }
        downloadedChapterKeys = found
    }

    private func hashedName(_ raw: String) -> String {
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func legacySafeName(_ raw: String) -> String {
        let data = Data(raw.utf8)
        return data.base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
    }
}

private final class DownloadSSLDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust,
           (challenge.protectionSpace.host.contains("remanga.org") || challenge.protectionSpace.host.contains("reimg")) {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}
