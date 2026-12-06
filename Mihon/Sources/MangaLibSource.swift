import Foundation

final class MangaLibSource: MangaSource, @unchecked Sendable {
    let id = "mangalib"
    let name = "MangaLib"
    let lang = "ru"
    let isJSPlugin = false

    private let apiBase = "https://api.cdnlibs.org/api"
    private let siteBase = "https://mangalib.me"
    private let session: URLSession
    private var cachedImageServer: String?
    private var cachedGenres: [CatalogGenre]?

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        try await fetchCatalog(urlString: "\(apiBase)/manga?site_id[]=1&page=\(page)")
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        try await fetchCatalog(urlString: "\(apiBase)/manga?site_id[]=1&sort_by=last_chapter_at&page=\(page)")
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            throw SourceError.invalidURL
        }
        return try await fetchCatalog(urlString: "\(apiBase)/manga?site_id[]=1&q=\(encoded)&page=\(page)")
    }

    func fetchFilteredManga(page: Int, query: String, filter: CatalogFilter) async throws -> MangaPage {
        var params: [String] = ["site_id[]=1", "page=\(page)"]

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty,
           let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            params.append("q=\(encoded)")
        }

        switch filter.sort {
        case .popular:
            break
        case .latest:
            params.append("sort_by=last_chapter_at")
        case .rating:
            params.append("sort_by=rate_avg")
        }

        switch filter.status {
        case .all: break
        case .ongoing: params.append("status[]=1")
        case .completed: params.append("status[]=2")
        case .hiatus: params.append("status[]=3")
        }

        switch filter.type {
        case .all: break
        case .manga: params.append("types[]=1")
        case .manhwa: params.append("types[]=5")
        case .manhua: params.append("types[]=6")
        }

        if !filter.include18Plus {
            params.append("caution[]=1")
            params.append("caution[]=2")
        }

        for gid in filter.selectedGenreIds.sorted() {
            params.append("genres[]=\(gid)")
        }
        for tid in filter.selectedTagIds.sorted() {
            params.append("tags[]=\(tid)")
        }

        return try await fetchCatalog(urlString: "\(apiBase)/manga?\(params.joined(separator: "&"))")
    }

    func fetchAvailableGenres() async -> [CatalogGenre] {
        if let cachedGenres { return cachedGenres }
        guard let data = try? await get(urlString: "\(apiBase)/constants?fields[]=genres&fields[]=tags"),
              let parsed = try? JSONDecoder().decode(MLGenreConstantsResponse.self, from: data) else {
            return []
        }

        let genres = (parsed.data.genres ?? [])
            .filter { $0.siteIds?.contains(1) ?? true }
            .map { CatalogGenre(id: "\($0.id)", name: $0.name, isTag: false) }

        let tags = (parsed.data.tags ?? [])
            .filter { $0.siteIds?.contains(1) ?? true }
            .map { CatalogGenre(id: "\($0.id)", name: $0.name, isTag: true) }

        let combined = genres + tags
        cachedGenres = combined
        return combined
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        let slug = manga.url.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? manga.url
        let fields = [
            "summary",
            "genres",
            "tags",
            "authors",
            "artists",
            "manga_status_id"
        ].map { "fields[]=\($0)" }.joined(separator: "&")

        let data = try await get(urlString: "\(apiBase)/manga/\(slug)?\(fields)")
        let response = try decode(MLDetailResponse.self, from: data)
        guard let d = response.data else { return manga }

        let genres = ((d.genres ?? []) + (d.tags ?? [])).compactMap { $0.name }
        let author = d.authors?.compactMap(\.name).first
        let artist = d.artists?.compactMap(\.name).first
        let status: MangaStatus
        switch d.status?.id {
        case 1: status = .ongoing
        case 2: status = .completed
        case 3: status = .onHiatus
        case 4: status = .cancelled
        default: status = .unknown
        }

        return SManga(
            sourceId: id,
            url: manga.url,
            title: nonEmpty(d.rusName) ?? nonEmpty(d.engName) ?? nonEmpty(d.name) ?? manga.title,
            author: author,
            artist: artist,
            description: d.summary?.text,
            genres: genres,
            status: status,
            thumbnailUrl: d.cover?.defaultUrl ?? d.cover?.thumbnail ?? manga.thumbnailUrl
        )
    }

    func fetchChapterList(_ manga: SManga) async throws -> [SChapter] {
        let slug = manga.url.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? manga.url
        let data = try await get(urlString: "\(apiBase)/manga/\(slug)/chapters")
        let response = try decode(MLChaptersResponse.self, from: data)

        return (response.data ?? []).reversed().map { ch in
            let vol = ch.volume?.value ?? ""
            let num = ch.number?.value ?? "0"
            let chNum = Double(num) ?? 0
            let volPart = vol.isEmpty ? "" : "Том \(vol) "
            let namePart = (ch.name?.isEmpty == false) ? " — \(ch.name!)" : ""
            let team = ch.branches?.first?.teams?.compactMap(\.name).first
            let date = ch.branches?.first?.createdAt.flatMap { ISO8601DateFormatter().date(from: $0) }

            return SChapter(
                url: "\(manga.url)|\(vol)|\(num)",
                name: "\(volPart)Глава \(num)\(namePart)",
                chapterNumber: chNum,
                dateUpload: date,
                scanlator: team
            )
        }
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        let parts = chapter.url.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else {
            throw SourceError.decodingError("Некорректный идентификатор главы MangaLib.")
        }
        let slug = parts[0].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? parts[0]
        let volume = parts[1].addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? parts[1]
        let number = parts[2].addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? parts[2]

        let imageHost = try await resolveImageServer()
        let data = try await get(urlString: "\(apiBase)/manga/\(slug)/chapter?number=\(number)&volume=\(volume)")
        let response = try decode(MLChapterPagesResponse.self, from: data)

        let headers = [
            "Referer": "\(siteBase)/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15"
        ]

        let pages = response.data?.pages ?? []
        return pages.enumerated().compactMap { index, page in
            guard let rawUrl = page.url, !rawUrl.isEmpty else { return nil }
            let fullUrl: String
            if rawUrl.hasPrefix("http") {
                fullUrl = rawUrl
            } else {
                var cleanPath = rawUrl
                while cleanPath.hasPrefix("/") {
                    cleanPath.removeFirst()
                }
                fullUrl = "\(imageHost)/\(cleanPath)"
            }
            return PageItem(
                index: index,
                imageUrl: fullUrl,
                headers: headers,
                width: page.width,
                height: page.height
            )
        }
    }

    // MARK: - Bookmarks Import

    func fetchUserBookmarks(
        userIdInput: String,
        status: Int = 0,
        bearerToken: String? = nil
    ) async throws -> [(manga: SManga, category: LibraryCategory, progressChapter: Double?)] {
        let trimmed = userIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let userId = Self.extractUserId(from: trimmed) else {
            throw SourceError.decodingError("Не удалось распознать ID пользователя MangaLib. Введите числовой ID или ссылку вида https://mangalib.me/ru/user/123456.")
        }

        var result: [(manga: SManga, category: LibraryCategory, progressChapter: Double?)] = []
        var page = 1

        while true {
            let urlString = "\(apiBase)/bookmarks?user_id=\(userId)&site_id[]=1&status=\(status)&page=\(page)"
            let data = try await get(urlString: urlString, bearerToken: bearerToken)
            let response = try decode(MLBookmarksResponse.self, from: data)

            let mapped = response.data.compactMap { item -> (manga: SManga, category: LibraryCategory, progressChapter: Double?)? in
                guard let m = item.media, let slug = m.slugUrl, !slug.isEmpty else { return nil }
                let sManga = SManga(
                    sourceId: id,
                    url: slug,
                    title: nonEmpty(m.rusName) ?? nonEmpty(m.engName) ?? nonEmpty(m.name) ?? slug,
                    author: nil,
                    artist: nil,
                    description: nil,
                    genres: [],
                    status: .unknown,
                    thumbnailUrl: m.cover?.defaultUrl ?? m.cover?.thumbnail
                )
                let category = LibraryCategory.fromMangaLibStatus(item.status)
                let prog = item.progress.flatMap { Double($0.value) }
                return (manga: sManga, category: category, progressChapter: prog)
            }
            result.append(contentsOf: mapped)

            if response.links?.next == nil || response.data.isEmpty {
                break
            }
            page += 1
        }

        return result
    }

    private static func extractUserId(from input: String) -> String? {
        if input.allSatisfy({ $0.isNumber }), !input.isEmpty {
            return input
        }
        let pattern = #"user/(\d+)"#
        if let range = input.range(of: pattern, options: .regularExpression) {
            let match = String(input[range])
            return match.replacingOccurrences(of: "user/", with: "")
        }
        return nil
    }

    // MARK: - Helpers

    private func fetchCatalog(urlString: String) async throws -> MangaPage {
        let data = try await get(urlString: urlString)
        let response = try decode(MLCatalogResponse.self, from: data)

        let mangas = response.data.compactMap { item -> SManga? in
            guard let slug = item.slugUrl, !slug.isEmpty else { return nil }
            return SManga(
                sourceId: id,
                url: slug,
                title: nonEmpty(item.rusName) ?? nonEmpty(item.engName) ?? nonEmpty(item.name) ?? slug,
                author: nil,
                artist: nil,
                description: nil,
                genres: [],
                status: .unknown,
                thumbnailUrl: item.cover?.defaultUrl ?? item.cover?.thumbnail
            )
        }

        let hasNext = response.links?.next != nil
        return MangaPage(mangas: mangas, hasNextPage: hasNext)
    }

    private func resolveImageServer() async throws -> String {
        if let cachedImageServer { return cachedImageServer }

        if let data = try? await get(urlString: "\(apiBase)/constants?fields[]=imageServers"),
           let parsed = try? JSONDecoder().decode(MLConstantsResponse.self, from: data),
           let server = parsed.data.imageServers?.first(where: { $0.siteIds?.contains(1) == true })?.url {
            let trimmed = server.hasSuffix("/") ? String(server.dropLast()) : server
            cachedImageServer = trimmed
            return trimmed
        }

        return "https://img2.imglib.info"
    }

    private func get(urlString: String, bearerToken: String? = nil) async throws -> Data {
        let resolvedURL = URL(string: urlString)
            ?? urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
        guard let url = resolvedURL else {
            throw SourceError.decodingError("Некорректный URL MangaLib: \(urlString)")
        }
        var request = URLRequest(url: url)
        request.setValue("1", forHTTPHeaderField: "Site-Id")
        request.setValue(siteBase, forHTTPHeaderField: "Origin")
        request.setValue("\(siteBase)/", forHTTPHeaderField: "Referer")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        if let token = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            let cleanToken = token.hasPrefix("Bearer ") ? token : "Bearer \(token)"
            request.setValue(cleanToken, forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SourceError.decodingError("HTTP \(http.statusCode) от MangaLib")
        }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch let decodingError as DecodingError {
            let detail: String
            switch decodingError {
            case .keyNotFound(let key, let ctx):
                let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
                detail = "нет ключа '\(key.stringValue)' по пути '\(path)'"
            case .typeMismatch(let t, let ctx):
                let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
                detail = "неверный тип \(t) по пути '\(path)'"
            case .valueNotFound(let t, let ctx):
                let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
                detail = "пустое значение \(t) по пути '\(path)'"
            case .dataCorrupted(let ctx):
                let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
                detail = "повреждённый JSON по пути '\(path)'"
            @unknown default:
                detail = decodingError.localizedDescription
            }
            throw SourceError.decodingError("Ошибка формата MangaLib: \(detail)")
        } catch {
            throw SourceError.decodingError(error.localizedDescription)
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }
}

// MARK: - MangaLib DTOs

private struct FlexibleString: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let str = try? container.decode(String.self) {
            value = str
        } else if let intVal = try? container.decode(Int.self) {
            value = String(intVal)
        } else if let dblVal = try? container.decode(Double.self) {
            value = String(dblVal)
        } else {
            value = ""
        }
    }
}

private struct MLCatalogResponse: Decodable {
    let data: [MLCatalogItem]
    let links: MLLinks?
}

private struct MLLinks: Decodable {
    let next: String?
}

private struct MLCatalogItem: Decodable {
    let slugUrl: String?
    let name: String?
    let rusName: String?
    let engName: String?
    let cover: MLCover?

    enum CodingKeys: String, CodingKey {
        case slugUrl = "slug_url"
        case name
        case rusName = "rus_name"
        case engName = "eng_name"
        case cover
    }
}

private struct MLCover: Decodable {
    let defaultUrl: String?
    let thumbnail: String?

    enum CodingKeys: String, CodingKey {
        case defaultUrl = "default"
        case thumbnail
    }
}

private struct MLDetailResponse: Decodable {
    let data: MLDetailData?
}

private struct FlexibleSummary: Decodable {
    let text: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let str = try? container.decode(String.self) {
            text = str
        } else if let node = try? container.decode(AnyJSONValue.self) {
            let extracted = node.extractPlainText().trimmingCharacters(in: .whitespacesAndNewlines)
            text = extracted.isEmpty ? nil : extracted
        } else {
            text = nil
        }
    }
}

private enum AnyJSONValue: Decodable {
    case string(String)
    case array([AnyJSONValue])
    case object([String: AnyJSONValue])
    case other

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let str = try? container.decode(String.self) {
            self = .string(str)
        } else if let arr = try? container.decode([AnyJSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: AnyJSONValue].self) {
            self = .object(obj)
        } else {
            self = .other
        }
    }

    func extractPlainText() -> String {
        switch self {
        case .string(let s):
            return s
        case .array(let arr):
            return arr.map { $0.extractPlainText() }.filter { !$0.isEmpty }.joined(separator: "\n")
        case .object(let dict):
            if case .string(let t)? = dict["text"] {
                return t
            }
            if let content = dict["content"] {
                return content.extractPlainText()
            }
            return ""
        case .other:
            return ""
        }
    }
}

private struct MLDetailData: Decodable {
    let name: String?
    let rusName: String?
    let engName: String?
    let summary: FlexibleSummary?
    let cover: MLCover?
    let genres: [MLNamedEntity]?
    let tags: [MLNamedEntity]?
    let authors: [MLNamedEntity]?
    let artists: [MLNamedEntity]?
    let status: MLStatus?

    enum CodingKeys: String, CodingKey {
        case name
        case rusName = "rus_name"
        case engName = "eng_name"
        case summary, cover, genres, tags, authors, artists, status
    }
}

private struct MLNamedEntity: Decodable {
    let name: String?
}

private struct MLStatus: Decodable {
    let id: Int?
}

private struct MLChaptersResponse: Decodable {
    let data: [MLChapterItem]?
}

private struct MLChapterItem: Decodable {
    let volume: FlexibleString?
    let number: FlexibleString?
    let name: String?
    let branches: [MLChapterBranch]?
}

private struct MLChapterBranch: Decodable {
    let createdAt: String?
    let teams: [MLNamedEntity]?

    enum CodingKeys: String, CodingKey {
        case createdAt = "created_at"
        case teams
    }
}

private struct MLChapterPagesResponse: Decodable {
    let data: MLChapterPagesData?
}

private struct MLChapterPagesData: Decodable {
    let pages: [MLPage]?
}

private struct MLPage: Decodable {
    let url: String?
    let width: Int?
    let height: Int?
}

private struct MLConstantsResponse: Decodable {
    let data: MLConstantsData
}

private struct MLConstantsData: Decodable {
    let imageServers: [MLImageServer]?
}

private struct MLImageServer: Decodable {
    let url: String
    let siteIds: [Int]?

    enum CodingKeys: String, CodingKey {
        case url
        case siteIds = "site_ids"
    }
}

private struct MLBookmarksResponse: Decodable {
    let data: [MLBookmarkItem]
    let links: MLLinks?
}

private struct MLBookmarkItem: Decodable {
    let status: Int?
    let progress: FlexibleString?
    let media: MLCatalogItem?
}

private struct MLGenreConstantsResponse: Decodable {
    let data: MLGenreConstantsData
}

private struct MLGenreConstantsData: Decodable {
    let genres: [MLGenreConstantItem]?
    let tags: [MLGenreConstantItem]?
}

private struct MLGenreConstantItem: Decodable {
    let id: Int
    let name: String
    let siteIds: [Int]?

    enum CodingKeys: String, CodingKey {
        case id, name
        case siteIds = "site_ids"
    }
}
