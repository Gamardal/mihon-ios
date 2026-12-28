import Foundation
import JavaScriptCore

final class HitomiSource: MangaSource {
    let id = "hitomi"
    let name = "Hitomi.la (18+)"
    let lang = "ru"
    let isJSPlugin = false

    private let ltnBase = "https://ltn.gold-usergeneratedcontent.net"
    private let thumbBase = "https://tn.gold-usergeneratedcontent.net"
    private let pageSize = 20
    private let session: URLSession
    private let cache = HitomiCache()

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        try await fetchByNozomi(path: "popular/week-russian.nozomi", page: page)
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        try await fetchByNozomi(path: "index-russian.nozomi", page: page)
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        try await fetchFilteredManga(page: page, query: query, filter: CatalogFilter())
    }

    func fetchFilteredManga(page: Int, query: String, filter: CatalogFilter) async throws -> MangaPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.allSatisfy(\.isNumber), !trimmed.isEmpty, let gid = UInt32(trimmed) {
            if let manga = try? await fetchGalleryCard(id: gid) {
                return MangaPage(mangas: [manga], hasNextPage: false)
            }
            return MangaPage(mangas: [], hasNextPage: false)
        }

        let langSuffix = hitomiLangSuffix(filter.language)

        if !filter.selectedGenreIds.isEmpty {
            var intersectedIds: [UInt32]?
            var intersectedSet: Set<UInt32>?

            for tagId in filter.selectedGenreIds.sorted() {
                let candidates = tagId.contains(":")
                    ? [tagId]
                    : [tagId, "female:\(tagId)", "male:\(tagId)"]

                var tagIds: [UInt32]?
                for candidate in candidates {
                    let encodedTag = candidate.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? candidate
                    let path = "tag/\(encodedTag)-\(langSuffix).nozomi"
                    if let loaded = try? await loadNozomiIds(path: path), !loaded.isEmpty {
                        tagIds = loaded
                        break
                    }
                }

                guard let foundIds = tagIds else {
                    return MangaPage(mangas: [], hasNextPage: false)
                }

                if intersectedIds == nil {
                    intersectedIds = foundIds
                    intersectedSet = Set(foundIds)
                } else if let currentSet = intersectedSet {
                    let newSet = currentSet.intersection(foundIds)
                    intersectedSet = newSet
                    intersectedIds = intersectedIds?.filter { newSet.contains($0) }
                }
            }

            let finalIds = intersectedIds ?? []
            let start = max(0, (page - 1) * pageSize)
            guard start < finalIds.count else {
                return MangaPage(mangas: [], hasNextPage: false)
            }
            let end = min(finalIds.count, start + pageSize)
            let mangas = await fetchCardsBatch(ids: Array(finalIds[start..<end]))

            if !trimmed.isEmpty {
                let filtered = mangas.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
                return MangaPage(mangas: filtered, hasNextPage: end < finalIds.count)
            }
            return MangaPage(mangas: mangas, hasNextPage: end < finalIds.count)
        }

        if !trimmed.isEmpty {
            let normalizedTag = trimmed.lowercased()
            let candidates = normalizedTag.contains(":")
                ? [normalizedTag]
                : [normalizedTag, "female:\(normalizedTag)", "male:\(normalizedTag)"]

            for candidate in candidates {
                let encodedTag = candidate.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? candidate
                if let tagPage = try? await fetchByNozomi(path: "tag/\(encodedTag)-\(langSuffix).nozomi", page: page),
                   !tagPage.mangas.isEmpty {
                    return tagPage
                }
            }

            let ids = try await loadNozomiIds(path: "index-\(langSuffix).nozomi")
            let candidateIds = Array(ids.prefix(120))
            let cards = await fetchCardsBatch(ids: candidateIds)
            let filtered = cards.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed) ||
                $0.genres.contains(where: { $0.localizedCaseInsensitiveContains(trimmed) })
            }
            return MangaPage(mangas: filtered, hasNextPage: false)
        }

        let path: String
        switch filter.sort {
        case .popular, .rating:
            path = "popular/week-\(langSuffix).nozomi"
        case .latest:
            path = "index-\(langSuffix).nozomi"
        }
        return try await fetchByNozomi(path: path, page: page)
    }

    func fetchAvailableGenres() async -> [CatalogGenre] {
        let baseTags: [CatalogGenre] = [
            CatalogGenre(id: "full color", name: "Полный цвет (Full Color)"),
            CatalogGenre(id: "uncensored", name: "Без цензуры (Uncensored)"),
            CatalogGenre(id: "mosaic censorship", name: "Мозаичная цензура"),
            CatalogGenre(id: "3d", name: "3D"),
            CatalogGenre(id: "doujinshi", name: "Додзинси (Doujinshi)"),
            CatalogGenre(id: "webtoon", name: "Вебтун (Webtoon)"),
            CatalogGenre(id: "translated", name: "Перевод (Translated)"),
            CatalogGenre(id: "group", name: "Группа (Group)"),
            CatalogGenre(id: "incest", name: "Инцест (Incest)"),
            CatalogGenre(id: "female:big breasts", name: "Большая грудь (Ж)"),
            CatalogGenre(id: "female:huge breasts", name: "Огромная грудь (Ж)"),
            CatalogGenre(id: "female:small breasts", name: "Маленькая грудь (Ж)"),
            CatalogGenre(id: "female:sole female", name: "Соло (Ж)"),
            CatalogGenre(id: "male:sole male", name: "Соло (М)"),
            CatalogGenre(id: "female:milf", name: "МИЛФ (Ж)"),
            CatalogGenre(id: "male:dilf", name: "ДИЛФ (М)"),
            CatalogGenre(id: "female:netorare", name: "НТР (Ж)"),
            CatalogGenre(id: "female:cheating", name: "Измена (Ж)"),
            CatalogGenre(id: "female:yuri", name: "Юри (Ж)"),
            CatalogGenre(id: "male:yaoi", name: "Яой (М)"),
            CatalogGenre(id: "female:futanari", name: "Футанари (Ж)"),
            CatalogGenre(id: "female:ahegao", name: "Ахегао (Ж)"),
            CatalogGenre(id: "female:nakadashi", name: "Накадаши (Ж)"),
            CatalogGenre(id: "female:paizuri", name: "Пайзури (Ж)"),
            CatalogGenre(id: "female:blowjob", name: "Оральный (Ж)"),
            CatalogGenre(id: "female:anal", name: "Анал (Ж)"),
            CatalogGenre(id: "female:x-ray", name: "Рентген (Ж)"),
            CatalogGenre(id: "female:mind break", name: "Слом разума (Ж)"),
            CatalogGenre(id: "female:mind control", name: "Контроль разума (Ж)"),
            CatalogGenre(id: "female:dark skin", name: "Тёмная кожа (Ж)"),
            CatalogGenre(id: "female:tanlines", name: "Загар (Ж)"),
            CatalogGenre(id: "female:gyaru", name: "Гяру (Ж)"),
            CatalogGenre(id: "female:glasses", name: "В очках (Ж)"),
            CatalogGenre(id: "female:swimsuit", name: "Купальник (Ж)"),
            CatalogGenre(id: "female:bikini", name: "Бикини (Ж)"),
            CatalogGenre(id: "female:bodysuit", name: "Боди (Ж)"),
            CatalogGenre(id: "female:stockings", name: "Чулки (Ж)"),
            CatalogGenre(id: "female:pantyhose", name: "Колготки (Ж)"),
            CatalogGenre(id: "female:lingerie", name: "Нижнее бельё (Ж)"),
            CatalogGenre(id: "female:schoolgirl uniform", name: "Школьная форма (Ж)"),
            CatalogGenre(id: "female:maid", name: "Горничные (Ж)"),
            CatalogGenre(id: "female:nurse", name: "Медсестра (Ж)"),
            CatalogGenre(id: "female:office lady", name: "Офисная леди (Ж)"),
            CatalogGenre(id: "female:teacher", name: "Учитель (Ж)"),
            CatalogGenre(id: "female:sister", name: "Сестра (Ж)"),
            CatalogGenre(id: "female:mother", name: "Мать (Ж)"),
            CatalogGenre(id: "female:twins", name: "Близнецы (Ж)"),
            CatalogGenre(id: "female:elf", name: "Эльфы (Ж)"),
            CatalogGenre(id: "female:demon girl", name: "Демонессы (Ж)"),
            CatalogGenre(id: "female:monster girl", name: "Монстродевушки (Ж)"),
            CatalogGenre(id: "female:kemonomimi", name: "Звероушки (Ж)"),
            CatalogGenre(id: "female:catgirl", name: "Неко (Ж)"),
            CatalogGenre(id: "female:fox girl", name: "Лисички (Ж)"),
            CatalogGenre(id: "female:vampire", name: "Вампиры (Ж)"),
            CatalogGenre(id: "female:bondage", name: "Бондаж (Ж)"),
            CatalogGenre(id: "female:collar", name: "Ошейник (Ж)"),
            CatalogGenre(id: "female:femdom", name: "Фемдом (Ж)"),
            CatalogGenre(id: "female:tentacles", name: "Тентакли (Ж)"),
            CatalogGenre(id: "female:rape", name: "Насилие (Ж)"),
            CatalogGenre(id: "female:sleeping", name: "Во сне (Ж)"),
            CatalogGenre(id: "female:sweating", name: "Пот (Ж)"),
            CatalogGenre(id: "female:lactation", name: "Лактация (Ж)"),
            CatalogGenre(id: "female:pregnant", name: "Беременность (Ж)"),
            CatalogGenre(id: "female:footjob", name: "Футджоб (Ж)"),
            CatalogGenre(id: "female:handjob", name: "Хэндджоб (Ж)"),
            CatalogGenre(id: "female:tomboy", name: "Томбой (Ж)"),
            CatalogGenre(id: "female:bbw", name: "Пышки (Ж)"),
            CatalogGenre(id: "female:tall girl", name: "Высокие (Ж)")
        ]

        if let cachedRemoteAllTags = await cache.getRemoteAllTags(), !cachedRemoteAllTags.isEmpty {
            return cachedRemoteAllTags
        }

        let remoteTags = await fetchAllTagsFromSite()
        if !remoteTags.isEmpty {
            let baseIds = Set(baseTags.map(\.id))
            let merged = baseTags + remoteTags.filter { !baseIds.contains($0.id) }
            await cache.setRemoteAllTags(merged)
            return merged
        }

        let knownIds = Set(baseTags.map(\.id))
        let discovered = await cache.getDiscoveredTags()
        let extra = discovered
            .filter { !knownIds.contains($0) }
            .sorted()
            .map { tag -> CatalogGenre in
                if tag.hasPrefix("female:") {
                    let clean = String(tag.dropFirst("female:".count))
                    return CatalogGenre(id: tag, name: "\(clean) (Ж)")
                } else if tag.hasPrefix("male:") {
                    let clean = String(tag.dropFirst("male:".count))
                    return CatalogGenre(id: tag, name: "\(clean) (М)")
                }
                return CatalogGenre(id: tag, name: tag)
            }
        return baseTags + extra
    }

    private func fetchAllTagsFromSite() async -> [CatalogGenre] {
        let letters = (97...122).map { String(UnicodeScalar($0)) } + ["123"]
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 4
        let fastSession = URLSession(configuration: config)
        defer { fastSession.finishTasksAndInvalidate() }

        return await withTaskGroup(of: [CatalogGenre].self) { group in
            for letter in letters {
                group.addTask {
                    guard let url = URL(string: "https://hitomi.la/alltags-\(letter).html") else { return [] }
                    var req = URLRequest(url: url, timeoutInterval: 4)
                    req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
                    guard let (data, resp) = try? await fastSession.data(for: req),
                          let http = resp as? HTTPURLResponse,
                          (200...299).contains(http.statusCode),
                          let html = String(data: data, encoding: .utf8) else {
                        return []
                    }
                    return Self.parseAllTagsHTML(html)
                }
            }

            var seen = Set<String>()
            var all: [CatalogGenre] = []
            for await chunk in group {
                for item in chunk where !seen.contains(item.id) {
                    seen.insert(item.id)
                    all.append(item)
                }
            }
            return all.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private static func parseAllTagsHTML(_ html: String) -> [CatalogGenre] {
        let pattern = #"href="/tag/([^"]+)-all\.html"[^>]*>([^<]+)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let ns = html as NSString
        return regex.matches(in: html, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges >= 3 else { return nil }
            let encodedTag = ns.substring(with: match.range(at: 1))
            let rawTag = encodedTag.removingPercentEncoding ?? encodedTag
            let displayRaw = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)

            if rawTag.hasPrefix("female:") {
                let clean = displayRaw.replacingOccurrences(of: "♀", with: "").trimmingCharacters(in: .whitespaces)
                return CatalogGenre(id: rawTag, name: "\(clean) (Ж)")
            } else if rawTag.hasPrefix("male:") {
                let clean = displayRaw.replacingOccurrences(of: "♂", with: "").trimmingCharacters(in: .whitespaces)
                return CatalogGenre(id: rawTag, name: "\(clean) (М)")
            } else {
                return CatalogGenre(id: rawTag, name: displayRaw)
            }
        }
    }

    private func hitomiLangSuffix(_ language: CatalogFilter.LanguageFilter) -> String {
        switch language {
        case .russian: return "russian"
        case .english: return "english"
        case .japanese: return "japanese"
        case .all: return "all"
        }
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        guard let gid = UInt32(manga.url) else { return manga }
        let info = try await fetchGalleryInfo(id: gid)
        return await mapGalleryToManga(info, id: gid)
    }

    func fetchChapterList(_ manga: SManga) async throws -> [SChapter] {
        [
            SChapter(
                url: manga.url,
                name: "Галерея #\(manga.url)",
                chapterNumber: 1,
                dateUpload: nil,
                scanlator: "Hitomi.la"
            )
        ]
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        guard let gid = UInt32(chapter.url) else {
            throw SourceError.invalidURL
        }
        let info = try await fetchGalleryInfo(id: gid)
        let ggScript = try await loadGGScript()
        let gg = HitomiGGEvaluator(script: ggScript)

        let headers = [
            "Referer": "https://hitomi.la/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15"
        ]

        return (info.files ?? []).enumerated().compactMap { index, file in
            guard let hash = file.hash, !hash.isEmpty else { return nil }
            let imageUrl = gg.webpURL(forHash: hash)
            return PageItem(
                index: index,
                imageUrl: imageUrl,
                headers: headers,
                width: file.width,
                height: file.height
            )
        }
    }

    // MARK: - Private Helpers

    private func fetchByNozomi(path: String, page: Int) async throws -> MangaPage {
        let ids = try await loadNozomiIds(path: path)
        let start = max(0, (page - 1) * pageSize)
        guard start < ids.count else {
            return MangaPage(mangas: [], hasNextPage: false)
        }
        let end = min(ids.count, start + pageSize)
        let slice = Array(ids[start..<end])
        let mangas = await fetchCardsBatch(ids: slice)
        return MangaPage(mangas: mangas, hasNextPage: end < ids.count)
    }

    private func loadNozomiIds(path: String) async throws -> [UInt32] {
        if let cached = await cache.getIndexIds(for: path), !cached.isEmpty {
            return cached
        }
        let data = try await get(urlString: "\(ltnBase)/\(path)")
        var ids: [UInt32] = []
        ids.reserveCapacity(data.count / 4)

        var offset = 0
        while offset + 4 <= data.count {
            let b0 = UInt32(data[offset]) << 24
            let b1 = UInt32(data[offset + 1]) << 16
            let b2 = UInt32(data[offset + 2]) << 8
            let b3 = UInt32(data[offset + 3])
            ids.append(b0 | b1 | b2 | b3)
            offset += 4
        }
        await cache.setIndexIds(ids, for: path)
        return ids
    }

    private func fetchCardsBatch(ids: [UInt32]) async -> [SManga] {
        await withTaskGroup(of: (Int, SManga?).self) { group in
            for (idx, gid) in ids.enumerated() {
                group.addTask {
                    let manga = try? await self.fetchGalleryCard(id: gid)
                    return (idx, manga)
                }
            }
            var ordered: [(Int, SManga)] = []
            for await (idx, manga) in group {
                if let manga {
                    ordered.append((idx, manga))
                }
            }
            return ordered.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private func fetchGalleryCard(id: UInt32) async throws -> SManga {
        let info = try await fetchGalleryInfo(id: id)
        return await mapGalleryToManga(info, id: id)
    }

    private func fetchGalleryInfo(id: UInt32) async throws -> HitomiGalleryInfo {
        let data = try await get(urlString: "\(ltnBase)/galleries/\(id).js")
        var text = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: "var galleryinfo = ") {
            text.removeSubrange(text.startIndex..<range.upperBound)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix(";") {
            text.removeLast()
        }
        guard let jsonData = text.data(using: .utf8) else {
            throw SourceError.decodingError("Пустой ответ galleryinfo Hitomi")
        }
        return try JSONDecoder().decode(HitomiGalleryInfo.self, from: jsonData)
    }

    private func mapGalleryToManga(_ info: HitomiGalleryInfo, id: UInt32) async -> SManga {
        let title = info.title ?? info.japaneseTitle ?? "Gallery #\(id)"
        let artists = (info.artists ?? []).compactMap(\.artist).joined(separator: ", ")
        let tags = (info.tags ?? []).compactMap(\.tag)
        await cache.insertDiscoveredTags(tags)

        var thumbUrl: String?
        if let hash = info.files?.first?.hash, hash.count >= 3 {
            let last1 = String(hash.suffix(1))
            let prev2 = String(hash.dropLast(1).suffix(2))
            thumbUrl = "\(thumbBase)/webpbigtn/\(last1)/\(prev2)/\(hash).webp"
        }

        return SManga(
            sourceId: self.id,
            url: "\(id)",
            title: title,
            author: artists.isEmpty ? nil : artists,
            artist: artists.isEmpty ? nil : artists,
            description: info.japaneseTitle,
            genres: tags,
            status: .completed,
            thumbnailUrl: thumbUrl
        )
    }

    private func loadGGScript() async throws -> String {
        if let cached = await cache.getFreshGGScript() {
            return cached
        }
        let data = try await get(urlString: "\(ltnBase)/gg.js")
        guard let script = String(data: data, encoding: .utf8), !script.isEmpty else {
            throw SourceError.decodingError("Не удалось загрузить gg.js Hitomi")
        }
        await cache.setGGScript(script)
        return script
    }

    private func get(urlString: String) async throws -> Data {
        guard let url = URL(string: urlString) else { throw SourceError.invalidURL }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("https://hitomi.la/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SourceError.decodingError("HTTP \(http.statusCode) от Hitomi.la")
        }
        return data
    }
}

private actor HitomiCache {
    private var ggScript: String?
    private var ggTime: Date?
    private var indexIds: [String: [UInt32]] = [:]
    private var discoveredTags: Set<String> = []
    private var remoteAllTags: [CatalogGenre]?

    func getFreshGGScript() -> String? {
        guard let ggScript, let ggTime, Date().timeIntervalSince(ggTime) < 600 else { return nil }
        return ggScript
    }

    func setGGScript(_ script: String) {
        ggScript = script
        ggTime = Date()
    }

    func getIndexIds(for path: String) -> [UInt32]? {
        indexIds[path]
    }

    func setIndexIds(_ ids: [UInt32], for path: String) {
        indexIds[path] = ids
    }

    func insertDiscoveredTags(_ tags: [String]) {
        for t in tags {
            discoveredTags.insert(t)
        }
    }

    func getDiscoveredTags() -> Set<String> {
        discoveredTags
    }

    func getRemoteAllTags() -> [CatalogGenre]? {
        remoteAllTags
    }

    func setRemoteAllTags(_ tags: [CatalogGenre]) {
        remoteAllTags = tags
    }
}

private final class HitomiGGEvaluator {
    private let context: JSContext?

    init(script: String) {
        let ctx = JSContext()
        ctx?.evaluateScript("var gg = {};\n" + script)
        self.context = ctx
    }

    func webpURL(forHash hash: String) -> String {
        let js = """
        (function() {
            var s = gg.s('\(hash)');
            var sub = 'w' + (1 + gg.m(parseInt(s, 10)));
            return 'https://' + sub + '.gold-usergeneratedcontent.net/' + gg.b + s + '/\(hash).webp';
        })()
        """
        if let result = context?.evaluateScript(js)?.toString(), result.hasPrefix("http") {
            return result
        }
        return "https://w1.gold-usergeneratedcontent.net/\(hash).webp"
    }
}

// MARK: - Hitomi DTOs

private struct HitomiGalleryInfo: Decodable {
    let title: String?
    let japaneseTitle: String?
    let artists: [HitomiArtist]?
    let tags: [HitomiTag]?
    let files: [HitomiFile]?

    enum CodingKeys: String, CodingKey {
        case title
        case japaneseTitle = "japanese_title"
        case artists, tags, files
    }
}

private struct HitomiArtist: Decodable {
    let artist: String?
}

private struct HitomiTag: Decodable {
    let tag: String?
}

private struct HitomiFile: Decodable {
    let hash: String?
    let width: Int?
    let height: Int?
}
