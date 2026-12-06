import Foundation

final class NHentaiSource: MangaSource, @unchecked Sendable {
    let id = "nhentai"
    let name = "nHentai (18+ / VPN)"
    let lang = "multi"
    let isJSPlugin = false

    private let baseURL = "https://nhentai.net"
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        try await fetchSearch(query: "russian", sort: "popular", page: page)
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        try await fetchSearch(query: "russian", sort: "date", page: page)
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        try await fetchFilteredManga(page: page, query: query, filter: CatalogFilter())
    }

    func fetchFilteredManga(page: Int, query: String, filter: CatalogFilter) async throws -> MangaPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.allSatisfy(\.isNumber), !trimmed.isEmpty {
            let data = try await get(urlString: "\(baseURL)/api/gallery/\(trimmed)")
            let gallery = try JSONDecoder().decode(NHGallery.self, from: data)
            return MangaPage(mangas: [mapGallery(gallery)], hasNextPage: false)
        }

        var parts: [String] = []
        switch filter.language {
        case .russian: parts.append("russian")
        case .english: parts.append("english")
        case .japanese: parts.append("japanese")
        case .all: break
        }
        if !trimmed.isEmpty {
            parts.append(trimmed)
        }
        let finalQuery = parts.joined(separator: " ")
        let sort = (filter.sort == .latest) ? "date" : "popular"

        if finalQuery.isEmpty {
            let data = try await get(urlString: "\(baseURL)/api/galleries/all?page=\(page)")
            let resp = try JSONDecoder().decode(NHSearchResponse.self, from: data)
            let mangas = (resp.result ?? []).map(mapGallery)
            let hasNext = page < (resp.numPages ?? 1)
            return MangaPage(mangas: mangas, hasNextPage: hasNext)
        }
        return try await fetchSearch(query: finalQuery, sort: sort, page: page)
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        let data = try await get(urlString: "\(baseURL)/api/gallery/\(manga.url)")
        let gallery = try JSONDecoder().decode(NHGallery.self, from: data)
        return mapGallery(gallery)
    }

    func fetchChapterList(_ manga: SManga) async throws -> [SChapter] {
        [
            SChapter(
                url: manga.url,
                name: "Галерея #\(manga.url)",
                chapterNumber: 1,
                dateUpload: nil,
                scanlator: "nHentai"
            )
        ]
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        let data = try await get(urlString: "\(baseURL)/api/gallery/\(chapter.url)")
        let gallery = try JSONDecoder().decode(NHGallery.self, from: data)
        let pages = gallery.images?.pages ?? []
        let mediaId = gallery.mediaId ?? ""

        let headers = [
            "Referer": "\(baseURL)/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15"
        ]

        return pages.enumerated().map { index, p in
            let ext = imageExt(from: p.t)
            let imageUrl = "https://i.nhentai.net/galleries/\(mediaId)/\(index + 1).\(ext)"
            return PageItem(
                index: index,
                imageUrl: imageUrl,
                headers: headers,
                width: p.w,
                height: p.h
            )
        }
    }

    // MARK: - Helpers

    private func fetchSearch(query: String, sort: String, page: Int) async throws -> MangaPage {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            throw SourceError.invalidURL
        }
        let urlString = "\(baseURL)/api/galleries/search?query=\(encoded)&sort=\(sort)&page=\(page)"
        let data = try await get(urlString: urlString)
        let resp = try JSONDecoder().decode(NHSearchResponse.self, from: data)
        let mangas = (resp.result ?? []).map(mapGallery)
        let hasNext = page < (resp.numPages ?? 1)
        return MangaPage(mangas: mangas, hasNextPage: hasNext)
    }

    private func mapGallery(_ g: NHGallery) -> SManga {
        let title = g.title?.pretty ?? g.title?.english ?? g.title?.japanese ?? "Gallery #\(g.idValue)"
        let tags = (g.tags ?? []).filter { $0.type == "tag" }.compactMap(\.name)
        let artists = (g.tags ?? []).filter { $0.type == "artist" }.compactMap(\.name).joined(separator: ", ")

        var thumbUrl: String?
        if let mediaId = g.mediaId, !mediaId.isEmpty {
            let ext = imageExt(from: g.images?.cover?.t)
            thumbUrl = "https://t.nhentai.net/galleries/\(mediaId)/cover.\(ext)"
        }

        return SManga(
            sourceId: id,
            url: "\(g.idValue)",
            title: title,
            author: artists.isEmpty ? nil : artists,
            artist: artists.isEmpty ? nil : artists,
            description: g.title?.japanese,
            genres: tags,
            status: .completed,
            thumbnailUrl: thumbUrl
        )
    }

    private func imageExt(from typeChar: String?) -> String {
        switch typeChar {
        case "p": return "png"
        case "g": return "gif"
        case "w": return "webp"
        default: return "jpg"
        }
    }

    private func get(urlString: String) async throws -> Data {
        guard let url = URL(string: urlString) else { throw SourceError.invalidURL }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("\(baseURL)/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SourceError.decodingError("HTTP \(http.statusCode) от nHentai (может требоваться VPN)")
        }
        return data
    }
}

// MARK: - nHentai DTOs

private struct NHSearchResponse: Decodable {
    let result: [NHGallery]?
    let numPages: Int?

    enum CodingKeys: String, CodingKey {
        case result
        case numPages = "num_pages"
    }
}

private struct NHGallery: Decodable {
    let id: NHFlexibleId
    let mediaId: String?
    let title: NHTitle?
    let images: NHImages?
    let tags: [NHTag]?

    var idValue: String { id.value }

    enum CodingKeys: String, CodingKey {
        case id, title, images, tags
        case mediaId = "media_id"
    }
}

private struct NHFlexibleId: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intVal = try? container.decode(Int.self) {
            value = String(intVal)
        } else if let strVal = try? container.decode(String.self) {
            value = strVal
        } else {
            value = "0"
        }
    }
}

private struct NHTitle: Decodable {
    let english: String?
    let japanese: String?
    let pretty: String?
}

private struct NHImages: Decodable {
    let pages: [NHImageInfo]?
    let cover: NHImageInfo?
}

private struct NHImageInfo: Decodable {
    let t: String?
    let w: Int?
    let h: Int?
}

private struct NHTag: Decodable {
    let type: String?
    let name: String?
}
