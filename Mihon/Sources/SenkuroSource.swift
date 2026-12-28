import Foundation

final class SenkuroSource: MangaSource {
    let id: String
    let name: String
    let lang = "ru"
    let isJSPlugin = false

    private let endpoint: URL
    private let session: URLSession
    private let cache = SenkuroCache()

    init(
        id: String = "senkuro",
        name: String = "Senkuro",
        endpointURL: String = "https://api.senkuro.com/graphql",
        session: URLSession = .shared
    ) {
        self.id = id
        self.name = name
        self.endpoint = URL(string: endpointURL)!
        self.session = session
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        try await fetchMangas(page: page, search: nil)
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        try await fetchMangas(page: page, search: nil)
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        try await fetchMangas(page: page, search: query)
    }

    func fetchFilteredManga(page: Int, query: String, filter: CatalogFilter) async throws -> MangaPage {
        try await fetchMangas(
            page: page,
            search: query,
            labels: Array(filter.selectedGenreIds)
        )
    }

    func fetchAvailableGenres() async -> [CatalogGenre] {
        if let cached = await cache.getGenres() { return cached }
        let query = """
        {
          labels(first: 100) {
            edges {
              node {
                slug
                titles { lang content }
              }
            }
          }
        }
        """
        guard let data = try? await executeGraphQL(query: query, variables: [:]),
              let resp = try? JSONDecoder().decode(SKLabelsResponse.self, from: data) else {
            return []
        }
        let result = (resp.data?.labels?.edges ?? []).compactMap { edge -> CatalogGenre? in
            guard let name = pickRussianTitle(edge.node.titles) else { return nil }
            return CatalogGenre(id: edge.node.slug, name: name)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        await cache.setGenres(result)
        return result
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        let query = """
        query($slug: String!) {
          manga(slug: $slug) {
            slug
            status
            titles { lang content }
            cover { original { url } }
            labels { titles { lang content } }
          }
        }
        """
        let data = try await executeGraphQL(query: query, variables: ["slug": manga.url])
        let response = try JSONDecoder().decode(SKDetailResponse.self, from: data)
        guard let m = response.data?.manga else { return manga }

        let title = pickRussianTitle(m.titles) ?? manga.title
        let genres = (m.labels ?? []).compactMap { pickRussianTitle($0.titles) }
        let status: MangaStatus
        switch m.status {
        case "ONGOING": status = .ongoing
        case "FINISHED": status = .completed
        case "PAUSED": status = .onHiatus
        case "CANCELLED": status = .cancelled
        default: status = .unknown
        }

        return SManga(
            sourceId: id,
            url: manga.url,
            title: title,
            author: nil,
            artist: nil,
            description: nil,
            genres: genres,
            status: status,
            thumbnailUrl: m.cover?.original?.url ?? manga.thumbnailUrl
        )
    }

    func fetchChapterList(_ manga: SManga) async throws -> [SChapter] {
        let detailQuery = """
        query($slug: String!) {
          manga(slug: $slug) {
            branches { id }
          }
        }
        """
        let detailData = try await executeGraphQL(query: detailQuery, variables: ["slug": manga.url])
        let detail = try JSONDecoder().decode(SKBranchesResponse.self, from: detailData)
        guard let branchId = detail.data?.manga?.branches?.first?.id else {
            return []
        }

        var allChapters: [SChapter] = []
        var afterCursor: String? = nil

        while true {
            let chaptersQuery = """
            query($branchId: ID!, $after: String) {
              mangaChapters(branchId: $branchId, first: 100, after: $after) {
                edges {
                  node {
                    slug
                    number
                    volume
                    name
                  }
                }
                pageInfo {
                  hasNextPage
                  endCursor
                }
              }
            }
            """
            var vars: [String: Any] = ["branchId": branchId]
            if let afterCursor {
                vars["after"] = afterCursor
            }
            let data = try await executeGraphQL(query: chaptersQuery, variables: vars)
            let resp = try JSONDecoder().decode(SKChaptersResponse.self, from: data)
            guard let conn = resp.data?.mangaChapters else { break }

            let mapped = conn.edges.map { edge -> SChapter in
                let ch = edge.node
                let chNum = Double(ch.number) ?? 0
                let volPart = (ch.volume?.isEmpty == false) ? "Том \(ch.volume!) " : ""
                let namePart = (ch.name?.isEmpty == false) ? " — \(ch.name!)" : ""
                return SChapter(
                    url: ch.slug,
                    name: "\(volPart)Глава \(ch.number)\(namePart)",
                    chapterNumber: chNum,
                    dateUpload: nil,
                    scanlator: "Senkuro"
                )
            }
            allChapters.append(contentsOf: mapped)

            if conn.pageInfo.hasNextPage, let nextCursor = conn.pageInfo.endCursor {
                afterCursor = nextCursor
            } else {
                break
            }
        }

        return allChapters.sorted { $0.chapterNumber > $1.chapterNumber }
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        let query = """
        query($slug: String!) {
          mangaChapter(slug: $slug) {
            pages {
              image {
                original {
                  url
                }
              }
            }
          }
        }
        """
        let data = try await executeGraphQL(query: query, variables: ["slug": chapter.url])
        let resp = try JSONDecoder().decode(SKPagesResponse.self, from: data)
        let pages = resp.data?.mangaChapter?.pages ?? []

        return pages.enumerated().compactMap { index, page in
            guard let url = page.image?.original?.url else { return nil }
            return PageItem(index: index, imageUrl: url)
        }
    }

    // MARK: - Helpers

    private func fetchMangas(page: Int, search: String?, labels: [String] = []) async throws -> MangaPage {
        let query = """
        query($first: Int!, $after: String, $search: String, $label: LabelFilter) {
          mangas(first: $first, after: $after, search: $search, label: $label) {
            edges {
              node {
                slug
                titles { lang content }
                cover { original { url } }
              }
            }
            pageInfo {
              hasNextPage
              endCursor
            }
          }
        }
        """
        let queryKey = "\(search?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")::\(labels.sorted().joined(separator: ","))"
        var vars: [String: Any] = ["first": 20]
        if page > 1, let cursor = await cache.getCursor(queryKey: queryKey, page: page - 1) {
            vars["after"] = cursor
        }
        if let search, !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            vars["search"] = search
        }
        if !labels.isEmpty {
            vars["label"] = ["include": labels]
        }

        let data = try await executeGraphQL(query: query, variables: vars)
        let resp = try JSONDecoder().decode(SKCatalogResponse.self, from: data)
        guard let conn = resp.data?.mangas else {
            return MangaPage(mangas: [], hasNextPage: false)
        }

        if let endCursor = conn.pageInfo.endCursor {
            await cache.setCursor(endCursor, queryKey: queryKey, page: page)
        }

        let mangas = conn.edges.map { edge -> SManga in
            let node = edge.node
            return SManga(
                sourceId: id,
                url: node.slug,
                title: pickRussianTitle(node.titles) ?? node.slug,
                author: nil,
                artist: nil,
                description: nil,
                genres: [],
                status: .unknown,
                thumbnailUrl: node.cover?.original?.url
            )
        }

        return MangaPage(mangas: mangas, hasNextPage: conn.pageInfo.hasNextPage)
    }

    private func executeGraphQL(query: String, variables: [String: Any]) async throws -> Data {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        if id == "senkognito" {
            request.setValue("https://ne.senkognito.com", forHTTPHeaderField: "Origin")
            request.setValue("https://ne.senkognito.com/", forHTTPHeaderField: "Referer")
            if let token = UserDefaults.standard.string(forKey: "senkognito_token"), !token.isEmpty {
                let clean = token.hasPrefix("Bearer ") ? token : "Bearer \(token)"
                request.setValue(clean, forHTTPHeaderField: "Authorization")
            }
            if let cookie = UserDefaults.standard.string(forKey: "senkognito_cookie"), !cookie.isEmpty {
                request.setValue(cookie, forHTTPHeaderField: "Cookie")
            }
        }

        let payload: [String: Any] = [
            "query": query,
            "variables": variables
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SourceError.decodingError("HTTP \(http.statusCode) от Senkuro")
        }
        return data
    }

    private func pickRussianTitle(_ titles: [SKLocalizedTitle]?) -> String? {
        guard let titles else { return nil }
        return titles.first(where: { $0.lang.uppercased() == "RU" })?.content
            ?? titles.first(where: { $0.lang.uppercased() == "EN" })?.content
            ?? titles.first?.content
    }
}

// MARK: - Senkuro Cache & DTOs

private actor SenkuroCache {
    private var cursors: [String: String] = [:]
    private var genres: [CatalogGenre]?

    func getCursor(queryKey: String, page: Int) -> String? {
        cursors["\(queryKey)#\(page)"]
    }

    func setCursor(_ cursor: String, queryKey: String, page: Int) {
        cursors["\(queryKey)#\(page)"] = cursor
    }

    func getGenres() -> [CatalogGenre]? { genres }
    func setGenres(_ value: [CatalogGenre]) { genres = value }
}

private struct SKLocalizedTitle: Decodable {
    let lang: String
    let content: String
}

private struct SKImageContainer: Decodable {
    let original: SKImageURL?
}

private struct SKImageURL: Decodable {
    let url: String
}

private struct SKPageInfo: Decodable {
    let hasNextPage: Bool
    let endCursor: String?
}

private struct SKCatalogResponse: Decodable {
    let data: SKCatalogData?
}

private struct SKCatalogData: Decodable {
    let mangas: SKMangaConnection?
}

private struct SKMangaConnection: Decodable {
    let edges: [SKMangaEdge]
    let pageInfo: SKPageInfo
}

private struct SKMangaEdge: Decodable {
    let node: SKMangaNode
}

private struct SKMangaNode: Decodable {
    let slug: String
    let titles: [SKLocalizedTitle]?
    let cover: SKImageContainer?
}

private struct SKDetailResponse: Decodable {
    let data: SKDetailData?
}

private struct SKDetailData: Decodable {
    let manga: SKDetailNode?
}

private struct SKDetailNode: Decodable {
    let slug: String
    let status: String?
    let titles: [SKLocalizedTitle]?
    let cover: SKImageContainer?
    let labels: [SKLabel]?
}

private struct SKLabel: Decodable {
    let titles: [SKLocalizedTitle]?
}

private struct SKBranchesResponse: Decodable {
    let data: SKBranchesData?
}

private struct SKBranchesData: Decodable {
    let manga: SKBranchesNode?
}

private struct SKBranchesNode: Decodable {
    let branches: [SKBranch]?
}

private struct SKBranch: Decodable {
    let id: String
}

private struct SKChaptersResponse: Decodable {
    let data: SKChaptersData?
}

private struct SKChaptersData: Decodable {
    let mangaChapters: SKChapterConnection?
}

private struct SKChapterConnection: Decodable {
    let edges: [SKChapterEdge]
    let pageInfo: SKPageInfo
}

private struct SKChapterEdge: Decodable {
    let node: SKChapterNode
}

private struct SKChapterNode: Decodable {
    let slug: String
    let number: String
    let volume: String?
    let name: String?
}

private struct SKPagesResponse: Decodable {
    let data: SKPagesData?
}

private struct SKPagesData: Decodable {
    let mangaChapter: SKPagesNode?
}

private struct SKPagesNode: Decodable {
    let pages: [SKPageItem]
}

private struct SKPageItem: Decodable {
    let image: SKImageContainer?
}

private struct SKLabelsResponse: Decodable {
    let data: SKLabelsData?
}

private struct SKLabelsData: Decodable {
    let labels: SKLabelConnection?
}

private struct SKLabelConnection: Decodable {
    let edges: [SKLabelEdge]
}

private struct SKLabelEdge: Decodable {
    let node: SKLabelNode
}

private struct SKLabelNode: Decodable {
    let slug: String
    let titles: [SKLocalizedTitle]?
}
