import Foundation
import UserNotifications

@MainActor
final class NotificationManager {
    static let shared = NotificationManager()

    private init() {}

    func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    func notifyNewChapters(mangaTitle: String, chapters: [SChapter]) {
        guard !chapters.isEmpty else { return }

        let content = UNMutableNotificationContent()
        content.title = mangaTitle
        if chapters.count == 1, let first = chapters.first {
            content.body = "Вышла новая глава: \(first.name)"
        } else {
            content.body = "Вышло новых глав: \(chapters.count)"
        }
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "mihon.newchapter.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
