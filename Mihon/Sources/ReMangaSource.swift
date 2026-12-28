import Foundation

final class ReMangaSource: MangaSource, @unchecked Sendable {
    let id = "remanga"
    let name = "ReManga"
    let lang = "ru"
    let isJSPlugin = false

    private let apiBase = "https://api.remanga.org/api/v2"
    private let siteBase = "https://remanga.org"
    private let session: URLSession
    private let sslDelegate = ReMangaSSLDelegate()

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        self.session = URLSession(configuration: config, delegate: sslDelegate, delegateQueue: nil)
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        let urlString = "\(apiBase)/search/catalog/?ordering=-rating&page=\(page)&count=20"
        return try await fetchCatalog(urlString: urlString)
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        let urlString = "\(apiBase)/search/catalog/?ordering=-chapter_date&page=\(page)&count=20"
        return try await fetchCatalog(urlString: urlString)
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        var components = URLComponents(string: "\(apiBase)/search/")
        components?.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "page", value: "\(page)"),
            URLQueryItem(name: "count", value: "20")
        ]
        guard let urlString = components?.url?.absoluteString else {
            throw SourceError.invalidURL
        }
        return try await fetchCatalog(urlString: urlString)
    }

    func fetchFilteredManga(page: Int, query: String, filter: CatalogFilter) async throws -> MangaPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return try await fetchSearchManga(page: page, query: trimmed)
        }

        var params: [String] = ["page=\(page)", "count=20"]
        switch filter.sort {
        case .popular:
            params.append("ordering=-votes")
        case .latest:
            params.append("ordering=-chapter_date")
        case .rating:
            params.append("ordering=-rating")
        }

        switch filter.status {
        case .all: break
        case .ongoing: params.append("status=1")
        case .completed: params.append("status=0")
        case .hiatus: params.append("status=2")
        }

        switch filter.type {
        case .all: break
        case .manga: params.append("types=1")
        case .manhwa: params.append("types=2")
        case .manhua: params.append("types=3")
        }

        for gid in filter.selectedGenreIds.sorted() {
            params.append("genres=\(gid)")
        }

        return try await fetchCatalog(urlString: "\(apiBase)/search/catalog/?\(params.joined(separator: "&"))")
    }

    func fetchAvailableGenres() async -> [CatalogGenre] {
        [
            CatalogGenre(id: "2", name: "Боевик"),
            CatalogGenre(id: "5", name: "Гарем"),
            CatalogGenre(id: "7", name: "Детектив"),
            CatalogGenre(id: "8", name: "Драма"),
            CatalogGenre(id: "52", name: "Исекай"),
            CatalogGenre(id: "12", name: "Комедия"),
            CatalogGenre(id: "15", name: "Мистика"),
            CatalogGenre(id: "19", name: "Приключения"),
            CatalogGenre(id: "20", name: "Психология"),
            CatalogGenre(id: "21", name: "Романтика"),
            CatalogGenre(id: "23", name: "Сверхъестественное"),
            CatalogGenre(id: "24", name: "Сёнен"),
            CatalogGenre(id: "26", name: "Спорт"),
            CatalogGenre(id: "27", name: "Триллер"),
            CatalogGenre(id: "28", name: "Ужасы"),
            CatalogGenre(id: "29", name: "Фантастика"),
            CatalogGenre(id: "30", name: "Фэнтези"),
            CatalogGenre(id: "31", name: "Школа"),
            CatalogGenre(id: "32", name: "Этти")
        ]
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        let data = try await get(urlString: "\(apiBase)/titles/\(manga.url)/")
        let d = try JSONDecoder().decode(RMDetailContent.self, from: data)

        let genres = (d.genres ?? []).map { $0.name }
        let thumb = resolveImageURL(d.cover?.high ?? d.cover?.mid ?? d.cover?.low)
        let plainDesc = d.description?
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let status: MangaStatus
        switch d.status?.id {
        case 0: status = .completed
        case 1: status = .ongoing
        case 2, 3: status = .onHiatus
        default: status = .unknown
        }

        return SManga(
            sourceId: id,
            url: manga.url,
            title: d.mainName ?? d.secondaryName ?? manga.title,
            author: nil,
            artist: nil,
            description: plainDesc,
            genres: genres,
            status: status,
            thumbnailUrl: thumb ?? manga.thumbnailUrl
        )
    }

    func fetchChapterList(_ manga: SManga) async throws -> [SChapter] {
        let detailData = try await get(urlString: "\(apiBase)/titles/\(manga.url)/")
        let detail = try JSONDecoder().decode(RMDetailContent.self, from: detailData)
        guard let branchId = detail.branches?.first?.id else {
            return []
        }

        var allChapters: [SChapter] = []
        var page = 1

        while true {
            let urlString = "\(apiBase)/titles/chapters/?branch_id=\(branchId)&ordering=-index&page=\(page)&count=100"
            let data = try await get(urlString: urlString)
            let response = try JSONDecoder().decode(RMChapterListResponse.self, from: data)
            let items = response.results

            if items.isEmpty { break }

            let mapped = items.map { ch -> SChapter in
                let chNum = Double(ch.chapter ?? "") ?? Double(ch.index ?? 0)
                let tomePart = ch.tome.map { "Том \($0) " } ?? ""
                let chPart = ch.chapter.map { "Глава \($0)" } ?? "Глава"
                let namePart = (ch.name?.isEmpty == false) ? " — \(ch.name!)" : ""
                let publisher = ch.publishers?.first?.name
                let date = ch.uploadDate.flatMap { ISO8601DateFormatter().date(from: $0) }

                return SChapter(
                    url: "\(ch.id)",
                    name: "\(tomePart)\(chPart)\(namePart)",
                    chapterNumber: chNum,
                    dateUpload: date,
                    scanlator: publisher
                )
            }

            allChapters.append(contentsOf: mapped)
            if response.next == nil || items.count < 100 { break }
            page += 1
        }

        return allChapters
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        let data = try await get(urlString: "\(apiBase)/titles/chapters/\(chapter.url)/")
        let response = try JSONDecoder().decode(RMChapterPagesContent.self, from: data)
        let rawPages = response.flattenedPages

        let headers = [
            "Referer": "\(siteBase)/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15"
        ]

        return rawPages.enumerated().compactMap { index, page in
            guard let link = resolveImageURL(page.link) else { return nil }
            return PageItem(index: index, imageUrl: link, headers: headers)
        }
    }

    // MARK: - Helpers

    private func fetchCatalog(urlString: String) async throws -> MangaPage {
        let data = try await get(urlString: urlString)
        let response = try JSONDecoder().decode(RMCatalogResponse.self, from: data)

        let mangas = response.results.map { item -> SManga in
            let thumb = resolveImageURL(item.cover?.mid ?? item.cover?.high ?? item.cover?.low)
            return SManga(
                sourceId: id,
                url: item.dir,
                title: item.mainName ?? item.secondaryName ?? item.dir,
                author: nil,
                artist: nil,
                description: nil,
                genres: (item.genres ?? []).map { $0.name },
                status: .unknown,
                thumbnailUrl: thumb
            )
        }

        let hasNext = response.next != nil || response.results.count >= 20
        return MangaPage(mangas: mangas, hasNextPage: hasNext)
    }

    private func get(urlString: String) async throws -> Data {
        guard let url = URL(string: urlString) else { throw SourceError.invalidURL }
        var request = URLRequest(url: url)
        request.setValue("\(siteBase)/", forHTTPHeaderField: "Referer")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SourceError.decodingError("HTTP \(http.statusCode) от ReManga")
        }
        return data
    }

    private func resolveImageURL(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("http") { return path }
        if path.hasPrefix("/") { return "\(siteBase)\(path)" }
        return "\(siteBase)/\(path)"
    }
}

private final class ReMangaSSLDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust,
           challenge.protectionSpace.host.contains("remanga.org") {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

// MARK: - ReManga v2 DTOs

private struct RMCatalogResponse: Decodable {
    let next: String?
    let results: [RMTitleItem]
}

private struct RMTitleItem: Decodable {
    let dir: String
    let mainName: String?
    let secondaryName: String?
    let cover: RMImage?
    let genres: [RMGenre]?

    enum CodingKeys: String, CodingKey {
        case dir
        case mainName = "main_name"
        case secondaryName = "secondary_name"
        case cover
        case genres
    }
}

private struct RMImage: Decodable {
    let high: String?
    let mid: String?
    let low: String?
}

private struct RMGenre: Decodable {
    let name: String
}

private struct RMDetailContent: Decodable {
    let dir: String?
    let mainName: String?
    let secondaryName: String?
    let description: String?
    let cover: RMImage?
    let genres: [RMGenre]?
    let status: RMStatus?
    let branches: [RMBranch]?

    enum CodingKeys: String, CodingKey {
        case dir
        case mainName = "main_name"
        case secondaryName = "secondary_name"
        case description
        case cover
        case genres
        case status
        case branches
    }
}

private struct RMStatus: Decodable {
    let id: Int?
}

private struct RMBranch: Decodable {
    let id: Int
}

private struct RMChapterListResponse: Decodable {
    let next: Int?
    let results: [RMChapterItem]
}

private struct RMChapterItem: Decodable {
    let id: Int
    let tome: Int?
    let chapter: String?
    let name: String?
    let index: Int?
    let uploadDate: String?
    let publishers: [RMPublisher]?

    enum CodingKeys: String, CodingKey {
        case id, tome, chapter, name, index, publishers
        case uploadDate = "upload_date"
    }
}

private struct RMPublisher: Decodable {
    let name: String
}

private struct RMChapterPagesContent: Decodable {
    let pages: [RMPageNode]

    var flattenedPages: [RMPageItem] {
        pages.flatMap { node -> [RMPageItem] in
            switch node {
            case .single(let item): return [item]
            case .group(let items): return items
            }
        }
    }
}

private enum RMPageNode: Decodable {
    case single(RMPageItem)
    case group([RMPageItem])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let item = try? container.decode(RMPageItem.self) {
            self = .single(item)
        } else if let group = try? container.decode([RMPageItem].self) {
            self = .group(group)
        } else {
            self = .group([])
        }
    }
}

private struct RMPageItem: Decodable {
    let link: String?
}
