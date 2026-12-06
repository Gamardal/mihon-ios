import Foundation

enum SourceError: LocalizedError {
    case invalidURL
    case networkError(Error)
    case decodingError(String)
    case jsExecutionError(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Некорректный URL источника."
        case .networkError(let error):
            return "Ошибка сети: \(error.localizedDescription)"
        case .decodingError(let details):
            return "Ошибка разбора ответа: \(details)"
        case .jsExecutionError(let message):
            return "Ошибка JS-плагина: \(message)"
        case .unsupported(let message):
            return message
        }
    }
}

protocol MangaSource: Sendable {
    var id: String { get }
    var name: String { get }
    var lang: String { get }
    var isJSPlugin: Bool { get }

    func fetchPopularManga(page: Int) async throws -> MangaPage
    func fetchLatestUpdates(page: Int) async throws -> MangaPage
    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage
    func fetchMangaDetails(_ manga: SManga) async throws -> SManga
    func fetchChapterList(_ manga: SManga) async throws -> [SChapter]
    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem]
    func fetchFilteredManga(page: Int, query: String, filter: CatalogFilter) async throws -> MangaPage
    func fetchAvailableGenres() async -> [CatalogGenre]
}

extension MangaSource {
    var info: SourceInfo {
        SourceInfo(id: id, name: name, lang: lang, isJSPlugin: isJSPlugin)
    }

    func fetchAvailableGenres() async -> [CatalogGenre] {
        []
    }

    func fetchFilteredManga(page: Int, query: String, filter: CatalogFilter) async throws -> MangaPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return try await fetchSearchManga(page: page, query: trimmed)
        }
        switch filter.sort {
        case .popular, .rating:
            return try await fetchPopularManga(page: page)
        case .latest:
            return try await fetchLatestUpdates(page: page)
        }
    }
}
