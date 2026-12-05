import Foundation
import UIKit

actor ImageCache {
    static let shared = ImageCache()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 80
        c.totalCostLimit = 120 * 1024 * 1024 // ~120 MB
        return c
    }()

    private var inFlightTasks: [String: Task<UIImage?, Never>] = [:]

    func cachedImage(for urlString: String) -> UIImage? {
        cache.object(forKey: urlString as NSString)
    }

    func loadImage(urlString: String, headers: [String: String]) async -> UIImage? {
        if let cached = cache.object(forKey: urlString as NSString) {
            return cached
        }

        if let existingTask = inFlightTasks[urlString] {
            return await existingTask.value
        }

        let task = Task<UIImage?, Never> {
            guard let url = URL(string: urlString) else { return nil }

            if url.isFileURL {
                if let img = UIImage(contentsOfFile: url.path) {
                    cache.setObject(img, forKey: urlString as NSString)
                    return img
                }
                return nil
            }

            var request = URLRequest(url: url, timeoutInterval: 25)
            headers.forEach { key, value in
                request.setValue(value, forHTTPHeaderField: key)
            }

            do {
                let (data, _) = try await URLSession.shared.data(for: request)
                if let img = UIImage(data: data) {
                    let cost = data.count
                    cache.setObject(img, forKey: urlString as NSString, cost: cost)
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
        let end = min(pages.count - 1, index + 4)
        guard start <= end else { return }

        for i in start...end {
            let page = pages[i]
            if cache.object(forKey: page.imageUrl as NSString) != nil { continue }
            Task {
                _ = await loadImage(urlString: page.imageUrl, headers: page.headers)
            }
        }
    }
}
