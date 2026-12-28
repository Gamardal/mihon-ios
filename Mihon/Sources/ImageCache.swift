import Foundation
import UIKit
import CryptoKit

actor ImageCache {
    static let shared = ImageCache()

    nonisolated let memoryCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 150
        c.totalCostLimit = 180 * 1024 * 1024 // ~180 MB
        return c
    }()

    private var inFlightTasks: [String: Task<UIImage?, Never>] = [:]
    private let fileManager = FileManager.default
    private let session: URLSession
    private let sslDelegate = ImageCacheSSLDelegate()

    private init() {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 12
        config.timeoutIntervalForRequest = 15
        config.urlCache = nil
        self.session = URLSession(configuration: config, delegate: sslDelegate, delegateQueue: nil)
    }

    private var coversDirURL: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("Mihon/Covers", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    nonisolated func cachedImageSync(for urlString: String) -> UIImage? {
        memoryCache.object(forKey: urlString as NSString)
    }

    func loadImage(
        urlString: String,
        headers: [String: String] = [:],
        persistOnDisk: Bool = false
    ) async -> UIImage? {
        if let cached = memoryCache.object(forKey: urlString as NSString) {
            return cached
        }

        if persistOnDisk, let diskImg = loadFromDisk(urlString: urlString) {
            memoryCache.setObject(diskImg, forKey: urlString as NSString)
            return diskImg
        }

        if let existingTask = inFlightTasks[urlString] {
            return await existingTask.value
        }

        let session = self.session
        let cache = self.memoryCache
        let diskURL = persistOnDisk ? self.coverFileURL(for: urlString) : nil

        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            let resolvedURL = URL(string: urlString)
                ?? urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
            guard let url = resolvedURL else { return nil }

            if url.isFileURL {
                if let img = UIImage(contentsOfFile: url.path) {
                    cache.setObject(img, forKey: urlString as NSString)
                    return img
                }
                return nil
            }

            var request = URLRequest(url: url, timeoutInterval: 15)
            request.setValue(
                headers["User-Agent"] ?? "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15",
                forHTTPHeaderField: "User-Agent"
            )
            if let referer = headers["Referer"] ?? ImageCache.inferredReferer(for: url) {
                request.setValue(referer, forHTTPHeaderField: "Referer")
            }
            headers.forEach { key, value in
                request.setValue(value, forHTTPHeaderField: key)
            }

            for attempt in 0..<2 {
                do {
                    let (data, response) = try await session.data(for: request)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        if attempt == 0 {
                            try? await Task.sleep(nanoseconds: 250_000_000)
                            continue
                        }
                        return nil
                    }
                    if let img = UIImage(data: data) {
                        let pixelCost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
                        cache.setObject(img, forKey: urlString as NSString, cost: max(data.count, pixelCost))
                        if let diskURL {
                            try? data.write(to: diskURL, options: .atomic)
                        }
                        return img
                    }
                } catch {
                    if attempt == 0 && !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        continue
                    }
                    return nil
                }
            }
            return nil
        }

        inFlightTasks[urlString] = task
        let result = await task.value
        inFlightTasks[urlString] = nil
        return result
    }

    func prefetch(pages: [PageItem], around index: Int) {
        let start = max(0, index)
        let end = min(pages.count - 1, index + 6)
        guard start <= end else { return }

        for i in start...end {
            let page = pages[i]
            if memoryCache.object(forKey: page.imageUrl as NSString) != nil { continue }
            Task {
                _ = await loadImage(urlString: page.imageUrl, headers: page.headers)
            }
        }
    }

    func clearCoverCache() {
        memoryCache.removeAllObjects()
        try? fileManager.removeItem(at: coversDirURL)
    }

    private static func inferredReferer(for url: URL) -> String? {
        let host = url.host?.lowercased() ?? ""
        if host.contains("remanga") || host.contains("reimg") {
            return "https://remanga.org/"
        }
        if host.contains("cdnlibs") || host.contains("imglib") || host.contains("mangalib") {
            return "https://mangalib.me/"
        }
        if host.contains("mangabuff") {
            return "https://mangabuff.ru/"
        }
        if host.contains("hitomi") || host.contains("gold-usergeneratedcontent") {
            return "https://hitomi.la/"
        }
        if host.contains("nhentai") {
            return "https://nhentai.net/"
        }
        if host.contains("desu") {
            return "https://desu.uno/"
        }
        return nil
    }

    private func coverFileURL(for urlString: String) -> URL {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return coversDirURL.appendingPathComponent("\(hex).img")
    }

    private func loadFromDisk(urlString: String) -> UIImage? {
        let fileURL = coverFileURL(for: urlString)
        guard fileManager.fileExists(atPath: fileURL.path) else { return nil }
        return UIImage(contentsOfFile: fileURL.path)
    }

    private func saveToDisk(data: Data, urlString: String) {
        let fileURL = coverFileURL(for: urlString)
        try? data.write(to: fileURL, options: .atomic)
    }
}

private final class ImageCacheSSLDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust,
           let host = Optional(challenge.protectionSpace.host.lowercased()),
           (host.contains("remanga") || host.contains("reimg")) {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}
