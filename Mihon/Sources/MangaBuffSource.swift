import Foundation

final class MangaBuffSource: MangaSource {
    let id = "mangabuff"
    let name = "MangaBuff"
    let lang = "ru"
    let isJSPlugin = false

    private let baseURL = "https://mangabuff.ru"
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        try await fetchCatalog(urlString: "\(baseURL)/manga?sort=rating&page=\(page)")
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        try await fetchCatalog(urlString: "\(baseURL)/manga?page=\(page)")
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        var components = URLComponents(string: "\(baseURL)/search")
        components?.queryItems = [
            URLQueryItem(name: "type", value: "manga"),
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "page", value: "\(page)")
        ]
        guard let urlString = components?.url?.absoluteString else {
            throw SourceError.invalidURL
        }
        return try await fetchCatalog(urlString: urlString)
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        let html = try await fetchHTML(urlString: "\(baseURL)/manga/\(manga.url)")

        let title = firstMatch(#"<h1[^>]*class="manga__name"[^>]*>([\s\S]*?)</h1>"#, in: html)?
            .strippingHTML() ?? manga.title
        let desc = firstMatch(#"<div[^>]*class="manga__description"[^>]*>([\s\S]*?)</div>"#, in: html)?
            .strippingHTML()

        let thumbRaw = firstMatch(#"<div[^>]*class="manga__img"[^>]*>[\s\S]*?<img[^>]+src="([^"]+)""#, in: html)
        let thumb = resolveURL(thumbRaw) ?? manga.thumbnailUrl

        return SManga(
            sourceId: id,
            url: manga.url,
            title: title,
            author: nil,
            artist: nil,
            description: desc,
            genres: manga.genres,
            status: .unknown,
            thumbnailUrl: thumb
        )
    }

    func fetchChapterList(_ manga: SManga) async throws -> [SChapter] {
        let html = try await fetchHTML(urlString: "\(baseURL)/manga/\(manga.url)")
        let escapedSlug = NSRegularExpression.escapedPattern(for: manga.url)
        let pattern = #"href="(https://mangabuff\.ru/manga/\#(escapedSlug)/([^"/]+)/([^"/"]+))""#
        let matches = allMatches(pattern, in: html)

        var seen = Set<String>()
        var chapters: [SChapter] = []

        for groups in matches {
            guard groups.count >= 4 else { continue }
            let vol = groups[2]
            let ch = groups[3]
            let relPath = "\(manga.url)/\(vol)/\(ch)"
            guard !seen.contains(relPath) else { continue }
            seen.insert(relPath)

            let chNum = Double(ch) ?? 0
            chapters.append(
                SChapter(
                    url: relPath,
                    name: "Том \(vol) Глава \(ch)",
                    chapterNumber: chNum,
                    dateUpload: nil,
                    scanlator: "MangaBuff"
                )
            )
        }

        return chapters
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        let html = try await fetchHTML(urlString: "\(baseURL)/manga/\(chapter.url)")
        let pattern = #"(?:src|data-src)="(https?://[^"]+/chapters/[^"]+\.(?:jpe?g|png|webp|gif))""#
        let matches = allMatches(pattern, in: html)

        var seen = Set<String>()
        var urls: [String] = []
        for groups in matches {
            guard groups.count >= 2 else { continue }
            let url = groups[1]
            if !seen.contains(url) {
                seen.insert(url)
                urls.append(url)
            }
        }

        let headers = [
            "Referer": "\(baseURL)/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15"
        ]

        return urls.enumerated().map { index, url in
            PageItem(index: index, imageUrl: url, headers: headers)
        }
    }

    // MARK: - Helpers

    private func fetchCatalog(urlString: String) async throws -> MangaPage {
        let html = try await fetchHTML(urlString: urlString)
        let cardPattern = #"<a[^>]+href="https://mangabuff\.ru/manga/([^"?#/]+)"[^>]*class="cards__item"[^>]*>([\s\S]*?)</a>"#
        let matches = allMatches(cardPattern, in: html)

        let mangas: [SManga] = matches.compactMap { groups in
            guard groups.count >= 3 else { return nil }
            let slug = groups[1]
            let body = groups[2]
            guard slug != "top" else { return nil }

            let name = firstMatch(#"<div[^>]*class="cards__name"[^>]*>([\s\S]*?)</div>"#, in: body)?
                .strippingHTML() ?? slug
            let imgPath = firstMatch(#"url\(['"]?([^'")]+)['"]?\)"#, in: body)

            return SManga(
                sourceId: id,
                url: slug,
                title: name,
                author: nil,
                artist: nil,
                description: nil,
                genres: [],
                status: .unknown,
                thumbnailUrl: resolveURL(imgPath)
            )
        }

        return MangaPage(mangas: mangas, hasNextPage: mangas.count >= 24)
    }

    private func fetchHTML(urlString: String) async throws -> String {
        guard let url = URL(string: urlString) else { throw SourceError.invalidURL }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("\(baseURL)/", forHTTPHeaderField: "Referer")

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SourceError.decodingError("HTTP \(http.statusCode) от MangaBuff")
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func resolveURL(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("http") { return path }
        if path.hasPrefix("/") { return "\(baseURL)\(path)" }
        return "\(baseURL)/\(path)"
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

private extension String {
    func strippingHTML() -> String {
        self.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
