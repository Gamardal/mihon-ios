import Foundation
import UIKit
import CryptoKit

actor ImageCache {
    static let shared = ImageCache()

    // Синхронный потокобезопасный доступ к NSCache без лишних await-прыжков в UI
    nonisolated let memoryCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 120
        c.totalCostLimit = 160 * 1024 * 1024 // ~160 MB
        return c
    }()

    private var inFlightTasks: [String: Task<UIImage?, Never>] = [:]
    private let fileManager = FileManager.default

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

        let task = Task<UIImage?, Never> {
            let resolvedURL = URL(string: urlString)
                ?? urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
            guard let url = resolvedURL else { return nil }

            if url.isFileURL {
                if let img = UIImage(contentsOfFile: url.path) {
                    memoryCache.setObject(img, forKey: urlString as NSString)
                    return img
                }
                return nil
            }

            var request = URLRequest(url: url, timeoutInterval: 25)
            if headers["User-Agent"] == nil {
                request.setValue(
                    "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15",
                    forHTTPHeaderField: "User-Agent"
                )
            }
            headers.forEach { key, value in
                request.setValue(value, forHTTPHeaderField: key)
            }

            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return nil
                }
                if let img = UIImage(data: data) {
                    memoryCache.setObject(img, forKey: urlString as NSString, cost: data.count)
                    if persistOnDisk {
                        saveToDisk(data: data, urlString: urlString)
                    }
                    return img
                }
            } catch {
                return nil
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
        try? fileManager.removeItem(at: coversDirURL)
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
