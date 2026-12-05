import Foundation
import SwiftUI

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var activeDownloads: Set<String> = []
    @Published private(set) var progressByChapter: [String: Double] = [:]
    @Published private(set) var downloadedChapterKeys: Set<String> = []
    @Published var lastError: String?

    private let fileManager = FileManager.default
    private let session: URLSession
    private let sslDelegate = DownloadSSLDelegate()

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
        let mFolder = safeName(mangaKey)
        let cFolder = safeName(chapterKey)
        return downloadsRootURL
            .appendingPathComponent(mFolder, isDirectory: true)
            .appendingPathComponent(cFolder, isDirectory: true)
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
            .filter { ["jpg", "jpeg", "png", "webp", "gif"].contains($0.pathExtension.lowercased()) }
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
        defer {
            activeDownloads.remove(key)
            progressByChapter.removeValue(forKey: key)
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

            let markerFile = dir.appendingPathComponent(".chapter_key")
            try? key.data(using: .utf8)?.write(to: markerFile)

            let total = pages.count
            var completedCount = 0

            // Скачиваем параллельно батчами по 4 страницы для высокой скорости
            let batchSize = 4
            var offset = 0
            while offset < total {
                let end = min(offset + batchSize, total)
                let slice = Array(pages[offset..<end])

                try await withThrowingTaskGroup(of: (Int, Data, String).self) { group in
                    for page in slice {
                        group.addTask {
                            let resolvedURL = URL(string: page.imageUrl)
                                ?? page.imageUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
                            guard let url = resolvedURL else {
                                throw SourceError.decodingError("Некорректный URL страницы: \(page.imageUrl)")
                            }
                            let data: Data
                            if url.isFileURL {
                                data = try Data(contentsOf: url)
                            } else {
                                var request = URLRequest(url: url, timeoutInterval: 30)
                                page.headers.forEach { k, v in request.setValue(v, forHTTPHeaderField: k) }
                                let (fetched, response) = try await self.session.data(for: request)
                                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                                    throw SourceError.decodingError("HTTP \(http.statusCode) на стр. \(page.index + 1)")
                                }
                                data = fetched
                            }
                            let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
                            return (page.index, data, ext)
                        }
                    }

                    for try await (index, data, ext) in group {
                        let fileName = String(format: "%04d.%@", index, ext)
                        let destURL = dir.appendingPathComponent(fileName)
                        try data.write(to: destURL, options: .atomic)
                        completedCount += 1
                        progressByChapter[key] = Double(completedCount) / Double(total)
                    }
                }

                offset = end
            }

            downloadedChapterKeys.insert(key)
        } catch {
            lastError = "Ошибка скачивания «\(chapter.name)»: \(error.localizedDescription)"
            let dir = chapterDirectoryURL(mangaKey: manga.uniqueKey, chapterKey: key)
            try? fileManager.removeItem(at: dir)
        }
    }

    func downloadChapters(manga: MangaRecord, chapters: [ChapterRecord]) async {
        for ch in chapters where !isChapterDownloaded(chapterKey: ch.uniqueKey) {
            await downloadChapter(manga: manga, chapter: ch)
        }
    }

    func deleteDownloadedChapter(mangaKey: String, chapterKey: String) {
        let dir = chapterDirectoryURL(mangaKey: mangaKey, chapterKey: chapterKey)
        try? fileManager.removeItem(at: dir)
        downloadedChapterKeys.remove(chapterKey)
    }

    func clearAllDownloads() {
        try? fileManager.removeItem(at: downloadsRootURL)
        downloadedChapterKeys.removeAll()
    }

    func totalDownloadedSizeString() -> String {
        guard let enumerator = fileManager.enumerator(
            at: downloadsRootURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return "0 Б"
        }

        var totalBytes: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                totalBytes += Int64(size)
            }
        }
        return ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    private func scanDownloadedChapters() {
        var found = Set<String>()
        guard let enumerator = fileManager.enumerator(
            at: downloadsRootURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for case let fileURL as URL in enumerator where fileURL.lastPathComponent == ".chapter_key" {
            if let data = try? Data(contentsOf: fileURL),
               let key = String(data: data, encoding: .utf8) {
                found.insert(key)
            }
        }
        downloadedChapterKeys = found
    }

    private func safeName(_ raw: String) -> String {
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
