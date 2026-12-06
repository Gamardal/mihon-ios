import Foundation

final class DesuSource: MangaSource {
    let id = "desu"
    let name = "Desu"
    let lang = "ru"
    let isJSPlugin = false

    private let baseURL = "https://desu.uno"
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        try await fetchCatalog(urlString: "\(baseURL)/manga/?order_by=popular&page=\(page)")
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        try await fetchCatalog(urlString: "\(baseURL)/manga/?order_by=updated&page=\(page)")
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            throw SourceError.invalidURL
        }
        return try await fetchCatalog(urlString: "\(baseURL)/manga/?search=\(encoded)&page=\(page)")
    }

    func fetchFilteredManga(page: Int, query: String, filter: CatalogFilter) async throws -> MangaPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var params: [String] = ["page=\(page)"]
        if !trimmed.isEmpty,
           let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            params.append("search=\(encoded)")
        }

        switch filter.sort {
        case .popular: params.append("order_by=popular")
        case .latest: params.append("order_by=updated")
        case .rating: params.append("order_by=popular")
        }

        switch filter.type {
        case .all: break
        case .manga: params.append("kinds=manga")
        case .manhwa: params.append("kinds=manhwa")
        case .manhua: params.append("kinds=manhua")
        }

        return try await fetchCatalog(urlString: "\(baseURL)/manga/?\(params.joined(separator: "&"))")
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        let data = try await get(urlString: "\(baseURL)/api/manga/\(manga.url)")
        let response = try JSONDecoder().decode(DesuDetailResponse.self, from: data)
        let m = response.manga

        let status: MangaStatus
        switch m.status {
        case "ongoing": status = .ongoing
        case "released": status = .completed
        case "paused": status = .onHiatus
        case "discontinued": status = .cancelled
        default: status = .unknown
        }

        return SManga(
            sourceId: id,
            url: manga.url,
            title: nonEmpty(m.russian) ?? nonEmpty(m.name) ?? manga.title,
            author: nil,
            artist: nil,
            description: m.description,
            genres: (m.genres ?? []).compactMap(\.russian),
            status: status,
            thumbnailUrl: m.cover?.preview ?? manga.thumbnailUrl
        )
    }

    func fetchChapterList(_ manga: SManga) async throws -> [SChapter] {
        let data = try await get(urlString: "\(baseURL)/api/manga/\(manga.url)/chapters")
        let response = try JSONDecoder().decode(DesuChaptersResponse.self, from: data)

        return (response.chapters ?? []).map { ch in
            let numStr = ch.number ?? "0"
            let chNum = Double(numStr) ?? 0
            let volPart = (ch.volume?.isEmpty == false) ? "Том \(ch.volume!) " : ""
            let titlePart = (ch.title?.isEmpty == false) ? " — \(ch.title!)" : ""
            let date = ch.publishDate.map { Date(timeIntervalSince1970: TimeInterval($0)) }

            return SChapter(
                url: "\(manga.url)/\(ch.id)",
                name: "\(volPart)Глава \(numStr)\(titlePart)",
                chapterNumber: chNum,
                dateUpload: date,
                scanlator: "Desu"
            )
        }
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        let parts = chapter.url.split(separator: "/").map(String.init)
        guard parts.count == 2 else {
            throw SourceError.decodingError("Некорректный путь главы Desu.")
        }
        let mangaId = parts[0]
        let chapterId = parts[1]

        let data = try await get(urlString: "\(baseURL)/api/manga/\(mangaId)/chapters/\(chapterId)")
        let response = try JSONDecoder().decode(DesuChapterPagesResponse.self, from: data)
        let pages = response.chapter?.pages ?? []

        let headers = [
            "Referer": "\(baseURL)/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15"
        ]

        return pages.enumerated().compactMap { index, p in
            guard let url = p.url, !url.isEmpty else { return nil }
            return PageItem(
                index: index,
                imageUrl: url,
                headers: headers,
                width: p.width,
                height: p.height
            )
        }
    }

    // MARK: - Helpers

    private func fetchCatalog(urlString: String) async throws -> MangaPage {
        let data = try await get(urlString: urlString)
        let html = String(data: data, encoding: .utf8) ?? ""

        let itemPattern = #"<li[^>]*class="[^"]*memberListItem[^"]*"[^>]*>([\s\S]*?)</li>"#
        let blocks = allMatches(itemPattern, in: html)

        var mangas: [SManga] = []
        var seenIds = Set<String>()

        for groups in blocks {
            guard groups.count >= 2 else { continue }
            let block = groups[1]

            guard let id = firstMatch(#"href="manga/[^"]+?\.(\d+)/""#, in: block),
                  !seenIds.contains(id) else {
                continue
            }
            seenIds.insert(id)

            let title = firstMatch(#"class="animeTitle[^"]*"[^>]*title="([^"]+)""#, in: block)
                ?? firstMatch(#"class="animeTitle[^"]*"[^>]*>([^<]+)<"#, in: block)
                ?? "Манга #\(id)"

            let thumb = firstMatch(#"url\('([^']+)'\)"#, in: block)
                ?? "https://static.desu.uno/data/manga/covers/preview/\(id).jpg"

            mangas.append(
                SManga(
                    sourceId: id == "" ? self.id : self.id,
                    url: id,
                    title: decodeHTMLEntities(title),
                    author: nil,
                    artist: nil,
                    description: nil,
                    genres: [],
                    status: .unknown,
                    thumbnailUrl: thumb
                )
            )
        }

        let hasNext = html.contains("Вперёд &gt;") || html.contains("Вперёд >")
        return MangaPage(mangas: mangas, hasNextPage: hasNext)
    }

    private func get(urlString: String) async throws -> Data {
        guard let url = URL(string: urlString) else { throw SourceError.invalidURL }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("\(baseURL)/", forHTTPHeaderField: "Referer")

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SourceError.decodingError("HTTP \(http.statusCode) от Desu")
        }
        return data
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    private func decodeHTMLEntities(_ str: String) -> String {
        str.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#039;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private func allMatches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            (0..<match.numberOfRanges).map { idx in
                let range = match.range(at: idx)
                return range.location != NSNotFound ? ns.substring(with: range) : ""
            }
        }
    }
}

// MARK: - Desu DTOs

private struct DesuDetailResponse: Decodable {
    let manga: DesuMangaDetail
}

private struct DesuMangaDetail: Decodable {
    let id: Int
    let name: String?
    let russian: String?
    let status: String?
    let description: String?
    let cover: DesuCover?
    let genres: [DesuGenre]?
}

private struct DesuCover: Decodable {
    let preview: String?
}

private struct DesuGenre: Decodable {
    let russian: String?
}

private struct DesuChaptersResponse: Decodable {
    let chapters: [DesuChapterItem]?
}

private struct DesuChapterItem: Decodable {
    let id: Int
    let volume: String?
    let number: String?
    let title: String?
    let publishDate: Int?

    enum CodingKeys: String, CodingKey {
        case id, volume, number, title
        case publishDate = "publish_date"
    }
}

private struct DesuChapterPagesResponse: Decodable {
    let chapter: DesuChapterPages?
}

private struct DesuChapterPages: Decodable {
    let pages: [DesuPage]?
}

private struct DesuPage: Decodable {
    let url: String?
    let width: Int?
    let height: Int?
}
