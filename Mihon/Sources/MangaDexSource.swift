import Foundation

final class MangaDexSource: MangaSource {
    let id = "mangadex"
    let name = "MangaDex"
    let lang = "multi"
    let isJSPlugin = false

    private let baseURL = "https://api.mangadex.org"
    private let pageSize = 20
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        try await fetchMangaList(page: page, query: nil, orderBy: "followedCount")
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        try await fetchMangaList(page: page, query: nil, orderBy: "latestUploadedChapter")
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        try await fetchMangaList(page: page, query: query, orderBy: "relevance")
    }

    func fetchFilteredManga(page: Int, query: String, filter: CatalogFilter) async throws -> MangaPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let orderBy: String
        if !trimmed.isEmpty {
            orderBy = "relevance"
        } else {
            switch filter.sort {
            case .popular: orderBy = "followedCount"
            case .latest: orderBy = "latestUploadedChapter"
            case .rating: orderBy = "rating"
            }
        }
        return try await fetchMangaList(page: page, query: trimmed.isEmpty ? nil : trimmed, orderBy: orderBy, filter: filter)
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        guard var components = URLComponents(string: "\(baseURL)/manga/\(manga.url)") else {
            throw SourceError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "includes[]", value: "author"),
            URLQueryItem(name: "includes[]", value: "artist"),
            URLQueryItem(name: "includes[]", value: "cover_art")
        ]
        guard let url = components.url else { throw SourceError.invalidURL }

        let data = try await fetchData(from: url)
        let response = try JSONDecoder().decode(MDEntityResponse<MDMangaData>.self, from: data)
        return mapManga(response.data)
    }

    func fetchChapterList(_ manga: SManga) async throws -> [SChapter] {
        var allChapters: [SChapter] = []
        var offset = 0
        let limit = 100

        while true {
            guard var components = URLComponents(string: "\(baseURL)/manga/\(manga.url)/feed") else {
                throw SourceError.invalidURL
            }
            components.queryItems = [
                URLQueryItem(name: "limit", value: "\(limit)"),
                URLQueryItem(name: "offset", value: "\(offset)"),
                URLQueryItem(name: "translatedLanguage[]", value: "ru"),
                URLQueryItem(name: "translatedLanguage[]", value: "en"),
                URLQueryItem(name: "includes[]", value: "scanlation_group"),
                URLQueryItem(name: "order[chapter]", value: "desc"),
                URLQueryItem(name: "contentRating[]", value: "safe"),
                URLQueryItem(name: "contentRating[]", value: "suggestive"),
                URLQueryItem(name: "contentRating[]", value: "erotica"),
                URLQueryItem(name: "contentRating[]", value: "pornographic")
            ]
            guard let url = components.url else { throw SourceError.invalidURL }

            let data = try await fetchData(from: url)
            let response = try JSONDecoder().decode(MDListResponse<MDChapterData>.self, from: data)

            let mapped = response.data.map { item -> SChapter in
                let chNum = Double(item.attributes.chapter ?? "") ?? 0
                let volPrefix = item.attributes.volume.map { "Том \($0) " } ?? ""
                let chTitle = item.attributes.chapter.map { "Глава \($0)" } ?? "Ваншот"
                let suffix = (item.attributes.title?.isEmpty == false) ? " — \(item.attributes.title!)" : ""
                let langTag = item.attributes.translatedLanguage.map { " [\($0.uppercased())]" } ?? ""
                let scanlator = item.relationships
                    .first(where: { $0.type == "scanlation_group" })?
                    .attributes?["name"]?.stringValue

                let date = item.attributes.publishAt.flatMap { ISO8601DateFormatter().date(from: $0) }

                return SChapter(
                    url: item.id,
                    name: "\(volPrefix)\(chTitle)\(suffix)\(langTag)",
                    chapterNumber: chNum,
                    dateUpload: date,
                    scanlator: scanlator
                )
            }

            allChapters.append(contentsOf: mapped)
            offset += limit
            if offset >= response.total || response.data.isEmpty {
                break
            }
        }

        return allChapters
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        guard let url = URL(string: "\(baseURL)/at-home/server/\(chapter.url)") else {
            throw SourceError.invalidURL
        }
        let data = try await fetchData(from: url)
        let response = try JSONDecoder().decode(MDAtHomeResponse.self, from: data)
        let hash = response.chapter.hash
        let host = response.baseUrl

        return response.chapter.data.enumerated().map { index, filename in
            PageItem(
                index: index,
                imageUrl: "\(host)/data/\(hash)/\(filename)"
            )
        }
    }

    // MARK: - Private Helpers

    private func fetchMangaList(page: Int, query: String?, orderBy: String, filter: CatalogFilter = CatalogFilter()) async throws -> MangaPage {
        let offset = max(0, (page - 1) * pageSize)
        guard var components = URLComponents(string: "\(baseURL)/manga") else {
            throw SourceError.invalidURL
        }
        var items: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: "\(pageSize)"),
            URLQueryItem(name: "offset", value: "\(offset)"),
            URLQueryItem(name: "includes[]", value: "cover_art"),
            URLQueryItem(name: "includes[]", value: "author"),
            URLQueryItem(name: "includes[]", value: "artist"),
            URLQueryItem(name: "contentRating[]", value: "safe"),
            URLQueryItem(name: "contentRating[]", value: "suggestive"),
            URLQueryItem(name: "order[\(orderBy)]", value: "desc")
        ]
        if filter.include18Plus {
            items.append(URLQueryItem(name: "contentRating[]", value: "erotica"))
            items.append(URLQueryItem(name: "contentRating[]", value: "pornographic"))
        }
        switch filter.status {
        case .all: break
        case .ongoing: items.append(URLQueryItem(name: "status[]", value: "ongoing"))
        case .completed: items.append(URLQueryItem(name: "status[]", value: "completed"))
        case .hiatus: items.append(URLQueryItem(name: "status[]", value: "hiatus"))
        }
        for tagId in filter.selectedGenreIds.sorted() {
            items.append(URLQueryItem(name: "includedTags[]", value: tagId))
        }
        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "title", value: query))
        } else {
            items.append(URLQueryItem(name: "availableTranslatedLanguage[]", value: "ru"))
        }
        components.queryItems = items

        guard let url = components.url else { throw SourceError.invalidURL }
        let data = try await fetchData(from: url)
        let response = try JSONDecoder().decode(MDListResponse<MDMangaData>.self, from: data)
        let mangas = response.data.map(mapManga)
        let hasNext = offset + response.data.count < response.total
        return MangaPage(mangas: mangas, hasNextPage: hasNext)
    }

    private func fetchData(from url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SourceError.decodingError("HTTP \(http.statusCode) от MangaDex")
        }
        return data
    }

    func fetchAvailableGenres() async -> [CatalogGenre] {
        guard let url = URL(string: "\(baseURL)/manga/tag"),
              let (data, _) = try? await session.data(from: url),
              let resp = try? JSONDecoder().decode(MDListResponse<MDTagWithID>.self, from: data) else {
            return []
        }
        return resp.data.compactMap { item in
            let name = item.attributes.name["ru"] ?? item.attributes.name["en"]
            guard let name else { return nil }
            return CatalogGenre(id: item.id, name: name, isTag: false)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func mapManga(_ item: MDMangaData) -> SManga {
        let title = item.attributes.title["ru"]
            ?? item.attributes.title["en"]
            ?? item.attributes.title["ja-ro"]
            ?? item.attributes.title.values.first
            ?? "Без названия"

        let description = item.attributes.description?["ru"]
            ?? item.attributes.description?["en"]
            ?? item.attributes.description?.values.first

        let coverFile = item.relationships
            .first(where: { $0.type == "cover_art" })?
            .attributes?["fileName"]?.stringValue

        let thumbnailUrl = coverFile.map {
            "https://uploads.mangadex.org/covers/\(item.id)/\($0).256.jpg"
        }

        let author = item.relationships
            .first(where: { $0.type == "author" })?
            .attributes?["name"]?.stringValue

        let artist = item.relationships
            .first(where: { $0.type == "artist" })?
            .attributes?["name"]?.stringValue

        let genres = (item.attributes.tags ?? []).compactMap {
            $0.attributes.name["ru"] ?? $0.attributes.name["en"]
        }

        let status: MangaStatus
        switch item.attributes.status {
        case "ongoing": status = .ongoing
        case "completed": status = .completed
        case "hiatus": status = .onHiatus
        case "cancelled": status = .cancelled
        default: status = .unknown
        }

        return SManga(
            sourceId: id,
            url: item.id,
            title: title,
            author: author,
            artist: artist,
            description: description,
            genres: genres,
            status: status,
            thumbnailUrl: thumbnailUrl
        )
    }
}

// MARK: - MangaDex API DTOs

private struct MDListResponse<T: Decodable>: Decodable {
    let data: [T]
    let total: Int
}

private struct MDEntityResponse<T: Decodable>: Decodable {
    let data: T
}

private struct MDMangaData: Decodable {
    let id: String
    let attributes: MDMangaAttributes
    let relationships: [MDRelationship]
}

private struct MDMangaAttributes: Decodable {
    let title: [String: String]
    let description: [String: String]?
    let status: String?
    let tags: [MDTag]?
}

private struct MDTag: Decodable {
    let attributes: MDTagAttributes
}

private struct MDTagWithID: Decodable {
    let id: String
    let attributes: MDTagAttributes
}

private struct MDTagAttributes: Decodable {
    let name: [String: String]
}

private struct MDRelationship: Decodable {
    let id: String
    let type: String
    let attributes: [String: AnyCodableValue]?
}

private struct MDChapterData: Decodable {
    let id: String
    let attributes: MDChapterAttributes
    let relationships: [MDRelationship]
}

private struct MDChapterAttributes: Decodable {
    let volume: String?
    let chapter: String?
    let title: String?
    let translatedLanguage: String?
    let publishAt: String?
}

private struct MDAtHomeResponse: Decodable {
    let baseUrl: String
    let chapter: MDAtHomeChapter
}

private struct MDAtHomeChapter: Decodable {
    let hash: String
    let data: [String]
}

private enum AnyCodableValue: Decodable {
    case string(String)
    case other

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let str = try? container.decode(String.self) {
            self = .string(str)
        } else {
            self = .other
        }
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}
