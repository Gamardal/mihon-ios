import Foundation
import WebKit

final class GroupleWebSource: MangaSource, @unchecked Sendable {
    let id: String
    let name: String
    let lang = "ru"
    let isJSPlugin = false

    let baseURL: String

    init(id: String, name: String, baseURL: String) {
        self.id = id
        self.name = name
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        let offset = max(0, (page - 1) * 70)
        return try await fetchCatalog(urlString: "\(baseURL)/list?sortType=rate&offset=\(offset)")
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        let offset = max(0, (page - 1) * 70)
        return try await fetchCatalog(urlString: "\(baseURL)/list?sortType=updated&offset=\(offset)")
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        guard page == 1 else { return MangaPage(mangas: [], hasNextPage: false) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(baseURL)/search/suggestion?query=\(encoded)") else {
            return MangaPage(mangas: [], hasNextPage: false)
        }

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("\(baseURL)/", forHTTPHeaderField: "Referer")

        let (data, _) = try await URLSession.shared.data(for: request)
        let resp = try JSONDecoder().decode(GroupleSuggestionResponse.self, from: data)

        let mangas = (resp.suggestions ?? []).compactMap { item -> SManga? in
            guard item.elementId?.type == "MANGA",
                  let slug = item.elementId?.linkName, !slug.isEmpty else {
                return nil
            }
            return SManga(
                sourceId: id,
                url: slug,
                title: item.value ?? slug,
                author: nil,
                artist: nil,
                description: item.additional,
                genres: [],
                status: .unknown,
                thumbnailUrl: resolveURL(item.thumbnail)
            )
        }
        return MangaPage(mangas: mangas, hasNextPage: false)
    }

    func fetchFilteredManga(page: Int, query: String, filter: CatalogFilter) async throws -> MangaPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return try await fetchSearchManga(page: page, query: trimmed)
        }
        let offset = max(0, (page - 1) * 70)
        let sortParam: String
        switch filter.sort {
        case .popular, .rating: sortParam = "rate"
        case .latest: sortParam = "updated"
        }
        return try await fetchCatalog(urlString: "\(baseURL)/list?sortType=\(sortParam)&offset=\(offset)")
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        let urlString = "\(baseURL)/\(manga.url)"
        let js = """
        (function() {
            var h1 = document.querySelector('h1.names .name, h1 .name, h1');
            var title = h1 ? h1.innerText.trim() : '';
            var descEl = document.querySelector('.manga-description, [itemprop="description"], .description');
            var desc = descEl ? descEl.innerText.trim() : '';
            var imgEl = document.querySelector('.picture-fotorama img, .subject-cover img, img[itemprop="image"]');
            var thumb = imgEl ? (imgEl.getAttribute('src') || imgEl.getAttribute('data-original') || '') : '';
            var genres = [];
            document.querySelectorAll('.elem_genre a, .genres a').forEach(function(a) {
                var t = a.innerText.trim();
                if (t) genres.push(t);
            });
            return JSON.stringify({ title: title, description: desc, thumbnailUrl: thumb, genres: genres });
        })()
        """
        let raw = try await GroupleWebRunner.shared.evaluate(urlString: urlString, waitSelector: "h1", script: js)
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return manga
        }

        let title = (dict["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? manga.title
        let desc = dict["description"] as? String
        let thumbRaw = dict["thumbnailUrl"] as? String
        let genres = dict["genres"] as? [String] ?? manga.genres

        return SManga(
            sourceId: id,
            url: manga.url,
            title: title,
            author: manga.author,
            artist: manga.artist,
            description: desc ?? manga.description,
            genres: genres,
            status: manga.status,
            thumbnailUrl: resolveURL(thumbRaw) ?? manga.thumbnailUrl
        )
    }

    func fetchChapterList(_ manga: SManga) async throws -> [SChapter] {
        let urlString = "\(baseURL)/\(manga.url)"
        let js = """
        (function() {
            var items = [];
            var seen = {};
            var links = document.querySelectorAll('a[href*="/vol"], .chapters-link a, table.table a');
            links.forEach(function(a) {
                var href = a.getAttribute('href') || '';
                if (href.indexOf('/vol') === -1) return;
                var cleanHref = href.split('?')[0];
                if (seen[cleanHref]) return;
                seen[cleanHref] = true;
                var name = a.innerText.trim();
                if (!name) return;
                items.push({ url: href, name: name });
            });
            return JSON.stringify(items);
        })()
        """
        let raw = try await GroupleWebRunner.shared.evaluate(urlString: urlString, waitSelector: "h1", script: js)
        guard let data = raw.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        return array.enumerated().compactMap { index, item in
            guard let href = item["url"] as? String,
                  let name = item["name"] as? String else { return nil }
            let clean = href.hasPrefix("/") ? String(href.dropFirst()) : href
            let num = extractChapterNumber(from: clean) ?? Double(array.count - index)
            return SChapter(
                url: clean,
                name: name,
                chapterNumber: num,
                dateUpload: nil,
                scanlator: self.name
            )
        }
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        let separator = chapter.url.contains("?") ? "&" : "?"
        let urlString = "\(baseURL)/\(chapter.url)\(separator)mtr=1"
        let js = """
        (function() {
            var urls = [];
            if (window.rm_h && Array.isArray(window.rm_h.pics)) {
                window.rm_h.pics.forEach(function(p) {
                    if (Array.isArray(p) && p.length >= 3) {
                        var full = (p[0] || '') + (p[2] || '');
                        if (full) urls.push(full);
                    } else if (typeof p === 'string') {
                        urls.push(p);
                    } else if (p && p.url) {
                        urls.push(p.url);
                    }
                });
            }
            if (urls.length === 0) {
                document.querySelectorAll('#mangaPicture, .manga-img, img[id*="manga"]').forEach(function(img) {
                    var s = img.getAttribute('src') || img.getAttribute('data-original') || '';
                    if (s) urls.push(s);
                });
            }
            return JSON.stringify(urls);
        })()
        """
        let raw = try await GroupleWebRunner.shared.evaluate(urlString: urlString, waitSelector: "#fotocontext, #mangaPicture, .reader-controller", script: js)
        guard let data = raw.data(using: .utf8),
              let urls = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return []
        }

        let headers = [
            "Referer": "\(baseURL)/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15"
        ]

        return urls.enumerated().compactMap { index, rawUrl in
            guard let resolved = resolveURL(rawUrl) else { return nil }
            return PageItem(index: index, imageUrl: resolved, headers: headers)
        }
    }

    // MARK: - Helpers

    private func fetchCatalog(urlString: String) async throws -> MangaPage {
        let js = """
        (function() {
            var items = [];
            var seen = {};
            var candidates = document.querySelectorAll('.tile, .tiles .tile, .manga-card, .col-sm-6, .card, article');
            if (candidates.length === 0) {
                candidates = document.querySelectorAll('a[href^="/"]');
            }
            candidates.forEach(function(node) {
                var a = node.tagName === 'A' ? node : node.querySelector('h3 a, .desc h3 a, a.non-hover, a[href^="/"]');
                if (!a) return;
                var href = a.getAttribute('href') || '';
                if (!href || href === '/' || href.indexOf('/list') === 0 || href.indexOf('/user') === 0 || href.indexOf('/internal') === 0 || href.indexOf('/news') === 0 || href.indexOf('/search') === 0) return;
                var slug = href.replace(/^\\//, '').split('?')[0].split('#')[0];
                if (!slug || slug.indexOf('/') !== -1 || seen[slug]) return;
                var img = node.querySelector('img') || a.querySelector('img');
                if (!img && node.tagName === 'A') return;
                seen[slug] = true;
                var title = (a.getAttribute('title') || (img ? img.getAttribute('alt') : '') || a.innerText || slug).trim();
                var thumb = img ? (img.getAttribute('data-original') || img.getAttribute('src') || '') : '';
                items.push({ url: slug, title: title, thumb: thumb });
            });
            return JSON.stringify(items);
        })()
        """
        let raw = try await GroupleWebRunner.shared.evaluate(urlString: urlString, waitSelector: ".tile, .tiles, h3, img", script: js)
        guard let data = raw.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return MangaPage(mangas: [], hasNextPage: false)
        }

        let mangas = array.compactMap { item -> SManga? in
            guard let url = item["url"] as? String,
                  let title = item["title"] as? String else { return nil }
            let thumb = resolveURL(item["thumb"] as? String)
            return SManga(
                sourceId: id,
                url: url,
                title: title,
                author: nil,
                artist: nil,
                description: nil,
                genres: [],
                status: .unknown,
                thumbnailUrl: thumb
            )
        }
        return MangaPage(mangas: mangas, hasNextPage: mangas.count >= 20)
    }

    private func resolveURL(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("//") { return "https:\(raw)" }
        if raw.hasPrefix("http") { return raw }
        if raw.hasPrefix("/") { return "\(baseURL)\(raw)" }
        return "\(baseURL)/\(raw)"
    }

    private func extractChapterNumber(from path: String) -> Double? {
        let parts = path.split(separator: "/").map(String.init)
        guard let last = parts.last else { return nil }
        let clean = last.split(separator: "?").first.map(String.init) ?? last
        return Double(clean)
    }
}

// MARK: - Hidden WKWebView Runner

@MainActor
private final class GroupleWebRunner: NSObject, WKNavigationDelegate {
    static let shared = GroupleWebRunner()

    private lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"
        wv.navigationDelegate = self
        return wv
    }()

    private var finishContinuation: CheckedContinuation<Void, Error>?
    private var isBusy = false

    func evaluate(urlString: String, waitSelector: String, script: String) async throws -> String {
        while isBusy {
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        isBusy = true
        defer { isBusy = false }

        guard let url = URL(string: urlString) else {
            throw SourceError.invalidURL
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.finishContinuation = continuation
            self.webView.load(URLRequest(url: url, timeoutInterval: 20))
        }

        // Ждём появления целевого селектора после выполнения клиентского JS (до 6 сек)
        for _ in 0..<24 {
            let ready = (try? await webView.evaluateJavaScript("document.querySelector('\(waitSelector)') !== null") as? Bool) ?? false
            if ready { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }

        let result = try await webView.evaluateJavaScript(script)
        return (result as? String) ?? ""
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishContinuation?.resume()
        finishContinuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishContinuation?.resume(throwing: error)
        finishContinuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishContinuation?.resume(throwing: error)
        finishContinuation = nil
    }
}

private struct GroupleSuggestionResponse: Decodable {
    let suggestions: [GroupleSuggestionItem]?
}

private struct GroupleSuggestionItem: Decodable {
    let value: String?
    let thumbnail: String?
    let additional: String?
    let elementId: GroupleElementId?
}

private struct GroupleElementId: Decodable {
    let type: String?
    let linkName: String?
}
