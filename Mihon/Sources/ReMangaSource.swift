import Foundation

final class ReMangaSource: MangaSource {
    let id = "remanga"
    let name = "ReManga"
    let lang = "ru"
    let isJSPlugin = false

    private let apiBase = "https://api.remanga.org/api"
    private let siteBase = "https://remanga.org"
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        let urlString = "\(apiBase)/search/catalog/?ordering=-rating&page=\(page)&count=20"
        return try await fetchCatalog(urlString: urlString, page: page)
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        let urlString = "\(apiBase)/search/catalog/?ordering=-chapter_date&page=\(page)&count=20"
        return try await fetchCatalog(urlString: urlString, page: page)
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            throw SourceError.invalidURL
        }
        let urlString = "\(apiBase)/search/?query=\(encoded)&page=\(page)&count=20"
        return try await fetchCatalog(urlString: urlString, page: page)
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        let data = try await get(urlString: "\(apiBase)/titles/\(manga.url)/")
        let response = try JSONDecoder().decode(RMDetailResponse.self, from: data)
        let c = response.content

        let genres = (c.genres ?? []).map { $0.name }
        let thumb = resolveImageURL(c.img?.high ?? c.img?.mid ?? c.img?.low)
        let plainDesc = c.description?
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let status: MangaStatus
        switch c.status?.id {
        case 0: status = .completed
        case 1: status = .ongoing
        case 2: status = .onHiatus
        default: status = .unknown
        }

        return SManga(
            sourceId: id,
            url: manga.url,
            title: c.rusName ?? c.enName ?? manga.title,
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
        let detail = try JSONDecoder().decode(RMDetailResponse.self, from: detailData)
        guard let branchId = detail.content.branches?.first?.id else {
            return []
        }

        var allChapters: [SChapter] = []
        var page = 1

        while true {
            let urlString = "\(apiBase)/titles/chapters/?branch_id=\(branchId)&ordering=-index&page=\(page)&count=100"
            let data = try await get(urlString: urlString)
            let response = try JSONDecoder().decode(RMChapterListResponse.self, from: data)
            let items = response.content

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
            if items.count < 100 { break }
            page += 1
        }

        return allChapters
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        let data = try await get(urlString: "\(apiBase)/titles/chapters/\(chapter.url)/")
        let response = try JSONDecoder().decode(RMChapterPagesResponse.self, from: data)
        let rawPages = response.content.flattenedPages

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

    private func fetchCatalog(urlString: String, page: Int) async throws -> MangaPage {
        let data = try await get(urlString: urlString)
        let response = try JSONDecoder().decode(RMCatalogResponse.self, from: data)

        let mangas = response.content.map { item -> SManga in
            let thumb = resolveImageURL(item.img?.mid ?? item.img?.high ?? item.img?.low)
            return SManga(
                sourceId: id,
                url: item.dir,
                title: item.rusName ?? item.enName ?? item.dir,
                author: nil,
                artist: nil,
                description: nil,
                genres: (item.genres ?? []).map { $0.name },
                status: .unknown,
                thumbnailUrl: thumb
            )
        }

        let hasNext = response.content.count >= 20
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

// MARK: - ReManga DTOs

private struct RMCatalogResponse: Decodable {
    let content: [RMTitleItem]
}

private struct RMTitleItem: Decodable {
    let dir: String
    let rusName: String?
    let enName: String?
    let img: RMImage?
    let genres: [RMGenre]?

    enum CodingKeys: String, CodingKey {
        case dir
        case rusName = "rus_name"
        case enName = "en_name"
        case img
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

private struct RMDetailResponse: Decodable {
    let content: RMDetailContent
}

private struct RMDetailContent: Decodable {
    let dir: String?
    let rusName: String?
    let enName: String?
    let description: String?
    let img: RMImage?
    let genres: [RMGenre]?
    let status: RMStatus?
    let branches: [RMBranch]?

    enum CodingKeys: String, CodingKey {
        case dir
        case rusName = "rus_name"
        case enName = "en_name"
        case description
        case img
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
    let content: [RMChapterItem]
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

private struct RMChapterPagesResponse: Decodable {
    let content: RMChapterPagesContent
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
