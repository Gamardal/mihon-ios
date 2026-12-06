import Foundation
import JavaScriptCore

final class HitomiSource: MangaSource, @unchecked Sendable {
    let id = "hitomi"
    let name = "Hitomi.la (18+)"
    let lang = "ru"
    let isJSPlugin = false

    private let ltnBase = "https://ltn.gold-usergeneratedcontent.net"
    private let thumbBase = "https://tn.gold-usergeneratedcontent.net"
    private let pageSize = 20
    private let session: URLSession

    private var cachedGGScript: String?
    private var cachedGGTime: Date?
    private var cachedIndexIds: [String: [UInt32]] = [:]
    private var discoveredTags: Set<String> = []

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

        if let tagId = filter.selectedGenreIds.first {
            let candidates = tagId.contains(":")
                ? [tagId]
                : [tagId, "female:\(tagId)", "male:\(tagId)"]

            for candidate in candidates {
                let encodedTag = candidate.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? candidate
                let path = "tag/\(encodedTag)-\(langSuffix).nozomi"
                if let pageResult = try? await fetchByNozomi(path: path, page: page),
                   !pageResult.mangas.isEmpty {
                    if !trimmed.isEmpty {
                        let filtered = pageResult.mangas.filter {
                            $0.title.localizedCaseInsensitiveContains(trimmed)
                        }
                        return MangaPage(mangas: filtered, hasNextPage: pageResult.hasNextPage)
                    }
                    return pageResult
                }
            }
            return MangaPage(mangas: [], hasNextPage: false)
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
            CatalogGenre(id: "female:big breasts", name: "Большая грудь (Big Breasts)"),
            CatalogGenre(id: "female:huge breasts", name: "Огромная грудь (Huge Breasts)"),
            CatalogGenre(id: "female:small breasts", name: "Маленькая грудь (Small Breasts)"),
            CatalogGenre(id: "female:sole female", name: "Соло Ж (Sole Female)"),
            CatalogGenre(id: "male:sole male", name: "Соло М (Sole Male)"),
            CatalogGenre(id: "female:milf", name: "МИЛФ (MILF)"),
            CatalogGenre(id: "male:dilf", name: "ДИЛФ (DILF)"),
            CatalogGenre(id: "female:netorare", name: "НТР (Netorare)"),
            CatalogGenre(id: "female:cheating", name: "Измена (Cheating)"),
            CatalogGenre(id: "female:yuri", name: "Юри (Yuri)"),
            CatalogGenre(id: "male:yaoi", name: "Яой (Yaoi)"),
            CatalogGenre(id: "female:futanari", name: "Футанари (Futanari)"),
            CatalogGenre(id: "female:ahegao", name: "Ахегао (Ahegao)"),
            CatalogGenre(id: "female:nakadashi", name: "Накадаши (Nakadashi)"),
            CatalogGenre(id: "female:paizuri", name: "Пайзури (Paizuri)"),
            CatalogGenre(id: "female:blowjob", name: "Оральный (Blowjob)"),
            CatalogGenre(id: "female:anal", name: "Анал (Anal)"),
            CatalogGenre(id: "female:x-ray", name: "Рентген (X-ray)"),
            CatalogGenre(id: "female:mind break", name: "Слом разума (Mind Break)"),
            CatalogGenre(id: "female:mind control", name: "Контроль разума (Mind Control)"),
            CatalogGenre(id: "female:dark skin", name: "Тёмная кожа (Dark Skin)"),
            CatalogGenre(id: "female:tanlines", name: "Загар (Tanlines)"),
            CatalogGenre(id: "female:gyaru", name: "Гяру (Gyaru)"),
            CatalogGenre(id: "female:glasses", name: "В очках (Glasses)"),
            CatalogGenre(id: "female:swimsuit", name: "Купальник (Swimsuit)"),
            CatalogGenre(id: "female:bikini", name: "Бикини (Bikini)"),
            CatalogGenre(id: "female:bodysuit", name: "Боди (Bodysuit)"),
            CatalogGenre(id: "female:stockings", name: "Чулки (Stockings)"),
            CatalogGenre(id: "female:pantyhose", name: "Колготки (Pantyhose)"),
            CatalogGenre(id: "female:lingerie", name: "Нижнее бельё (Lingerie)"),
            CatalogGenre(id: "female:schoolgirl uniform", name: "Школьная форма"),
            CatalogGenre(id: "female:maid", name: "Горничные (Maid)"),
            CatalogGenre(id: "female:nurse", name: "Медсестра (Nurse)"),
            CatalogGenre(id: "female:office lady", name: "Офисная леди (Office Lady)"),
            CatalogGenre(id: "female:teacher", name: "Учитель (Teacher)"),
            CatalogGenre(id: "female:sister", name: "Сестра (Sister)"),
            CatalogGenre(id: "female:mother", name: "Мать (Mother)"),
            CatalogGenre(id: "female:twins", name: "Близнецы (Twins)"),
            CatalogGenre(id: "female:elf", name: "Эльфы (Elf)"),
            CatalogGenre(id: "female:demon girl", name: "Демонессы (Demon Girl)"),
            CatalogGenre(id: "female:monster girl", name: "Монстродевушки"),
            CatalogGenre(id: "female:kemonomimi", name: "Звероушки (Kemonomimi)"),
            CatalogGenre(id: "female:catgirl", name: "Неко (Catgirl)"),
            CatalogGenre(id: "female:fox girl", name: "Лисички (Fox Girl)"),
            CatalogGenre(id: "female:vampire", name: "Вампиры (Vampire)"),
            CatalogGenre(id: "female:bondage", name: "Бондаж (Bondage)"),
            CatalogGenre(id: "female:collar", name: "Ошейник (Collar)"),
            CatalogGenre(id: "female:femdom", name: "Фемдом (Femdom)"),
            CatalogGenre(id: "female:tentacles", name: "Тентакли (Tentacles)"),
            CatalogGenre(id: "female:rape", name: "Насилие (Rape)"),
            CatalogGenre(id: "female:sleeping", name: "Во сне (Sleeping)"),
            CatalogGenre(id: "female:sweating", name: "Пот (Sweating)"),
            CatalogGenre(id: "female:lactation", name: "Лактация (Lactation)"),
            CatalogGenre(id: "female:pregnant", name: "Беременность (Pregnant)"),
            CatalogGenre(id: "female:footjob", name: "Футджоб (Footjob)"),
            CatalogGenre(id: "female:handjob", name: "Хэндджоб (Handjob)"),
            CatalogGenre(id: "female:tomboy", name: "Томбой (Tomboy)"),
            CatalogGenre(id: "female:bbw", name: "Пышки (BBW)"),
            CatalogGenre(id: "female:tall girl", name: "Высокие (Tall Girl)")
        ]

        let knownIds = Set(baseTags.map(\.id))
        let extra = discoveredTags
            .filter { !knownIds.contains($0) }
            .sorted()
            .map { CatalogGenre(id: $0, name: $0) }
        return baseTags + extra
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
        return mapGalleryToManga(info, id: gid)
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
        if let cached = cachedIndexIds[path], !cached.isEmpty {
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
        cachedIndexIds[path] = ids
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
        return mapGalleryToManga(info, id: id)
    }

    private func fetchGalleryInfo(id: UInt32) async throws -> HitomiGalleryInfo {
        let data = try await get(urlString: "\(ltnBase)/galleries/\(id).js")
        var text = String(data: data, encoding: .utf8) ?? ""
        if let range = text.range(of: "var galleryinfo = ") {
            text.removeSubrange(text.startIndex..<range.upperBound)
        }
        if text.hasSuffix(";") {
            text.removeLast()
        }
        guard let jsonData = text.data(using: .utf8) else {
            throw SourceError.decodingError("Пустой ответ galleryinfo Hitomi")
        }
        return try JSONDecoder().decode(HitomiGalleryInfo.self, from: jsonData)
    }

    private func mapGalleryToManga(_ info: HitomiGalleryInfo, id: UInt32) -> SManga {
        let title = info.title ?? info.japaneseTitle ?? "Gallery #\(id)"
        let artists = (info.artists ?? []).compactMap(\.artist).joined(separator: ", ")
        let tags = (info.tags ?? []).compactMap(\.tag)
        for t in tags {
            discoveredTags.insert(t)
        }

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
        if let cachedGGScript, let cachedGGTime, Date().timeIntervalSince(cachedGGTime) < 600 {
            return cachedGGScript
        }
        let data = try await get(urlString: "\(ltnBase)/gg.js")
        guard let script = String(data: data, encoding: .utf8), !script.isEmpty else {
            throw SourceError.decodingError("Не удалось загрузить gg.js Hitomi")
        }
        cachedGGScript = script
        cachedGGTime = Date()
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
