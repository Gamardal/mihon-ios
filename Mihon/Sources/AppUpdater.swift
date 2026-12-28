import Foundation

struct AppReleaseInfo: Identifiable {
    var id: String { tagName }
    let tagName: String
    let htmlUrl: String
    let ipaDownloadUrl: String?

    var trollStoreInstallURL: URL? {
        let target = ipaDownloadUrl ?? "https://github.com/Gamardal/mihon-ios/releases/latest/download/Mihon-unsigned.ipa"
        guard let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        return URL(string: "apple-magnifier://install?url=\(encoded)")
    }
}

@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()
    static let altStoreSourceURL = "https://github.com/Gamardal/mihon-ios/releases/latest/download/altstore-source.json"
    static let latestIpaURL = "https://github.com/Gamardal/mihon-ios/releases/latest/download/Mihon-unsigned.ipa"
    static let releasesPageURL = URL(string: "https://github.com/Gamardal/mihon-ios/releases")!
    static let actionsPageURL = URL(string: "https://github.com/Gamardal/mihon-ios/actions/workflows/build-ios.yml")!

    static var latestTrollStoreURL: URL? {
        guard let encoded = latestIpaURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return URL(string: "apple-magnifier://install?url=\(encoded)")
    }

    static var addToAltStoreURL: URL? {
        guard let encoded = altStoreSourceURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return URL(string: "altstore://source?url=\(encoded)")
    }

    static var addToSideStoreURL: URL? {
        guard let encoded = altStoreSourceURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return URL(string: "sidestore://source?url=\(encoded)")
    }

    @Published var isChecking = false
    @Published var latestRelease: AppReleaseInfo?
    @Published var statusMessage: String?

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.0"
    }

    private init() {}

    func checkForUpdates() async {
        isChecking = true
        statusMessage = nil
        latestRelease = nil
        defer { isChecking = false }

        guard let url = URL(string: "https://api.github.com/repos/Gamardal/mihon-ios/releases/latest") else { return }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                statusMessage = "Ошибка проверки обновлений (HTTP \(http.statusCode))"
                return
            }
            let dto = try JSONDecoder().decode(GHReleaseDTO.self, from: data)
            let cleanTag = dto.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            let ipaAsset = dto.assets.first(where: { $0.name.hasSuffix(".ipa") })?.browserDownloadUrl

            if cleanTag.compare(currentVersion, options: .numeric) == .orderedDescending {
                latestRelease = AppReleaseInfo(
                    tagName: dto.tagName,
                    htmlUrl: dto.htmlUrl,
                    ipaDownloadUrl: ipaAsset
                )
                statusMessage = "Доступна новая версия: \(dto.tagName)"
            } else {
                statusMessage = "Установлена актуальная версия (\(currentVersion))"
            }
        } catch {
            statusMessage = "Не удалось проверить обновления: \(error.localizedDescription)"
        }
    }
}

private struct GHReleaseDTO: Decodable {
    let tagName: String
    let htmlUrl: String
    let assets: [GHAssetDTO]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlUrl = "html_url"
        case assets
    }
}

private struct GHAssetDTO: Decodable {
    let name: String
    let browserDownloadUrl: String

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadUrl = "browser_download_url"
    }
}
