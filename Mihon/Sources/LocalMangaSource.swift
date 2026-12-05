import Foundation

final class LocalMangaSource: MangaSource {
    let id = "local"
    let name = "Локальные файлы"
    let lang = "local"
    let isJSPlugin = false

    private let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "heic"]

    static var localDirectoryURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("Mihon/Local", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        guard page == 1 else { return MangaPage(mangas: [], hasNextPage: false) }
        let root = Self.localDirectoryURL
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let mangas: [SManga] = contents.compactMap { folderURL in
            let isDir = (try? folderURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { return nil }
            let coverURL = findFirstImage(in: folderURL)
            return SManga(
                sourceId: id,
                url: folderURL.lastPathComponent,
                title: folderURL.lastPathComponent,
                author: "Локальный источник",
                artist: nil,
                description: "Папка: \(folderURL.path)",
                genres: ["Локально"],
                status: .unknown,
                thumbnailUrl: coverURL?.absoluteString
            )
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        return MangaPage(mangas: mangas, hasNextPage: false)
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        try await fetchPopularManga(page: page)
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        let all = try await fetchPopularManga(page: page)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        let filtered = all.mangas.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
        return MangaPage(mangas: filtered, hasNextPage: false)
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        manga
    }

    func fetchChapterList(_ manga: SManga) async throws -> [SChapter] {
        let mangaDir = Self.localDirectoryURL.appendingPathComponent(manga.url, isDirectory: true)
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: mangaDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let subdirs = contents.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        }.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending
        }

        if subdirs.isEmpty {
            let images = listImages(in: mangaDir)
            if images.isEmpty { return [] }
            return [
                SChapter(
                    url: manga.url,
                    name: "Глава 1",
                    chapterNumber: 1,
                    dateUpload: nil,
                    scanlator: "Локально"
                )
            ]
        }

        return subdirs.enumerated().map { index, dir in
            let num = Double(subdirs.count - index)
            return SChapter(
                url: "\(manga.url)/\(dir.lastPathComponent)",
                name: dir.lastPathComponent,
                chapterNumber: num,
                dateUpload: nil,
                scanlator: "Локально"
            )
        }
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        let chapterDir = Self.localDirectoryURL.appendingPathComponent(chapter.url, isDirectory: true)
        return listImages(in: chapterDir).enumerated().map { index, url in
            PageItem(index: index, imageUrl: url.absoluteString)
        }
    }

    private func listImages(in directory: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        return files
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func findFirstImage(in directory: URL) -> URL? {
        if let direct = listImages(in: directory).first {
            return direct
        }
        let subdirs = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for sub in subdirs {
            if let img = listImages(in: sub).first {
                return img
            }
        }
        return nil
    }
}
