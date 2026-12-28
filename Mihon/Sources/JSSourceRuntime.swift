import Foundation
import JavaScriptCore

final class JSSourceRuntime: MangaSource, @unchecked Sendable {
    let id: String
    let name: String
    let lang: String
    let isJSPlugin = true

    private let scriptCode: String
    private let queue = DispatchQueue(label: "app.mihon.ios.jsruntime", qos: .userInitiated)

    init(plugin: InstalledPluginRecord) {
        self.id = plugin.pluginId
        self.name = plugin.name
        self.lang = plugin.lang
        self.scriptCode = plugin.scriptCode
    }

    func fetchPopularManga(page: Int) async throws -> MangaPage {
        try await runJSFunction("getPopular", args: [page]) { value in
            try Self.parseMangaPage(from: value, sourceId: self.id)
        }
    }

    func fetchLatestUpdates(page: Int) async throws -> MangaPage {
        try await runJSFunction("getLatest", args: [page]) { value in
            try Self.parseMangaPage(from: value, sourceId: self.id)
        }
    }

    func fetchSearchManga(page: Int, query: String) async throws -> MangaPage {
        try await runJSFunction("searchManga", args: [page, query]) { value in
            try Self.parseMangaPage(from: value, sourceId: self.id)
        }
    }

    func fetchMangaDetails(_ manga: SManga) async throws -> SManga {
        try await runJSFunction("getMangaDetails", args: [manga.url]) { value in
            guard let dict = value.toDictionary() else {
                return manga
            }
            return Self.parseManga(dict: dict, sourceId: self.id, fallbackUrl: manga.url)
        }
    }

    func fetchChapterList(_ manga: SManga) async throws -> [SChapter] {
        try await runJSFunction("getChapterList", args: [manga.url]) { value in
            guard let array = value.toArray() as? [[AnyHashable: Any]] else {
                return []
            }
            return array.compactMap { item in
                guard let url = item["url"] as? String,
                      let name = item["name"] as? String else { return nil }
                let chNum = (item["chapterNumber"] as? NSNumber)?.doubleValue ?? 0
                return SChapter(
                    url: url,
                    name: name,
                    chapterNumber: chNum,
                    dateUpload: nil,
                    scanlator: item["scanlator"] as? String
                )
            }
        }
    }

    func fetchPageList(_ chapter: SChapter) async throws -> [PageItem] {
        try await runJSFunction("getPageList", args: [chapter.url]) { value in
            guard let array = value.toArray() else { return [] }
            return array.enumerated().compactMap { index, element in
                if let urlStr = element as? String {
                    return PageItem(index: index, imageUrl: urlStr)
                }
                if let dict = element as? [AnyHashable: Any],
                   let urlStr = dict["imageUrl"] as? String {
                    let headers = dict["headers"] as? [String: String] ?? [:]
                    return PageItem(index: index, imageUrl: urlStr, headers: headers)
                }
                return nil
            }
        }
    }

    // MARK: - JSContext Execution

    private func runJSFunction<T>(
        _ functionName: String,
        args: [Any],
        transform: @escaping (JSValue) throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let context = try self.createContext()
                    var runtimeError: String?
                    context.exceptionHandler = { _, exception in
                        runtimeError = exception?.toString() ?? "Неизвестная ошибка JS"
                    }
                    guard let fn = context.objectForKeyedSubscript(functionName),
                          !fn.isUndefined else {
                        throw SourceError.jsExecutionError("Функция \(functionName) не определена в плагине.")
                    }
                    guard let result = fn.call(withArguments: args) else {
                        throw SourceError.jsExecutionError(runtimeError ?? "Пустой результат от \(functionName).")
                    }
                    if let runtimeError {
                        throw SourceError.jsExecutionError(runtimeError)
                    }
                    if let exception = context.exception {
                        throw SourceError.jsExecutionError(exception.toString() ?? "Неизвестная ошибка JS")
                    }
                    let parsed = try transform(result)
                    continuation.resume(returning: parsed)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func createContext() throws -> JSContext {
        guard let context = JSContext() else {
            throw SourceError.jsExecutionError("Не удалось инициализировать JSContext.")
        }

        var lastError: String?
        context.exceptionHandler = { _, exception in
            lastError = exception?.toString()
        }

        let httpGet: @convention(block) (String, [String: String]?) -> String = { urlString, headers in
            guard let url = URL(string: urlString) else { return "" }
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.httpMethod = "GET"
            headers?.forEach { key, value in
                request.setValue(value, forHTTPHeaderField: key)
            }
            let semaphore = DispatchSemaphore(value: 0)
            let lock = NSLock()
            var responseString = ""
            let task = URLSession.shared.dataTask(with: request) { data, _, _ in
                if let data, let text = String(data: data, encoding: .utf8) {
                    lock.lock()
                    responseString = text
                    lock.unlock()
                }
                semaphore.signal()
            }
            task.resume()
            if semaphore.wait(timeout: .now() + 22) == .timedOut {
                task.cancel()
            }
            lock.lock()
            let output = responseString
            lock.unlock()
            return output
        }

        let logBlock: @convention(block) (String) -> Void = { message in
            print("[JSPlugin \(self.id)] \(message)")
        }

        context.setObject(httpGet, forKeyedSubscript: "httpGet" as NSString)
        context.setObject(logBlock, forKeyedSubscript: "nativeLog" as NSString)
        context.evaluateScript("var console = { log: function(m) { nativeLog(String(m)); } };")
        context.evaluateScript(scriptCode)

        if let lastError {
            throw SourceError.jsExecutionError(lastError)
        }
        return context
    }

    private static func parseMangaPage(from value: JSValue, sourceId: String) throws -> MangaPage {
        guard let dict = value.toDictionary() else {
            return MangaPage(mangas: [], hasNextPage: false)
        }
        let items = (dict["mangas"] as? [[AnyHashable: Any]] ?? []).map {
            parseManga(dict: $0, sourceId: sourceId, fallbackUrl: "")
        }
        let hasNext = (dict["hasNextPage"] as? Bool) ?? false
        return MangaPage(mangas: items, hasNextPage: hasNext)
    }

    private static func parseManga(dict: [AnyHashable: Any], sourceId: String, fallbackUrl: String) -> SManga {
        SManga(
            sourceId: sourceId,
            url: (dict["url"] as? String) ?? fallbackUrl,
            title: (dict["title"] as? String) ?? "Без названия",
            author: dict["author"] as? String,
            artist: dict["artist"] as? String,
            description: dict["description"] as? String,
            genres: dict["genres"] as? [String] ?? [],
            status: MangaStatus(rawValue: dict["status"] as? Int ?? 0) ?? .unknown,
            thumbnailUrl: dict["thumbnailUrl"] as? String
        )
    }
}
