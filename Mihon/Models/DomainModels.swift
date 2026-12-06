import Foundation

enum MangaStatus: Int, Codable, CaseIterable, Sendable {
    case unknown = 0
    case ongoing = 1
    case completed = 2
    case licensed = 3
    case publishingFinished = 4
    case cancelled = 5
    case onHiatus = 6

    var localizedTitle: String {
        switch self {
        case .unknown: return "Неизвестно"
        case .ongoing: return "Онгоинг"
        case .completed: return "Завершена"
        case .licensed: return "Лицензирована"
        case .publishingFinished: return "Выпуск завершён"
        case .cancelled: return "Отменена"
        case .onHiatus: return "На паузе"
        }
    }
}

enum ReadingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case leftToRight = "ltr"
    case rightToLeft = "rtl"
    case webtoon = "webtoon"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leftToRight: return "Слева направо"
        case .rightToLeft: return "Справа налево (Манга)"
        case .webtoon: return "Вебтун (Вертикально)"
        }
    }
}

enum LibraryCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case reading
    case planned
    case completed
    case favorites
    case dropped
    case uncategorized

    var id: String { rawValue }

    var title: String {
        switch self {
        case .reading: return "Читаю"
        case .planned: return "В планах"
        case .completed: return "Прочитано"
        case .favorites: return "Любимое"
        case .dropped: return "Брошено"
        case .uncategorized: return "Без категории"
        }
    }

    static func fromMangaLibStatus(_ status: Int?) -> LibraryCategory {
        switch status {
        case 1: return .reading
        case 2: return .planned
        case 3: return .dropped
        case 4: return .completed
        case 5: return .favorites
        default: return .reading
        }
    }
}

struct SManga: Identifiable, Hashable, Codable, Sendable {
    var id: String { "\(sourceId)::\(url)" }
    let sourceId: String
    let url: String
    var title: String
    var author: String?
    var artist: String?
    var description: String?
    var genres: [String]
    var status: MangaStatus
    var thumbnailUrl: String?
}

struct SChapter: Identifiable, Hashable, Codable, Sendable {
    var id: String { url }
    let url: String
    var name: String
    var chapterNumber: Double
    var dateUpload: Date?
    var scanlator: String?
}

struct PageItem: Identifiable, Hashable, Codable, Sendable {
    var id: Int { index }
    let index: Int
    let imageUrl: String
    var headers: [String: String] = [:]
    var width: Int? = nil
    var height: Int? = nil

    var aspectRatio: CGFloat? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return CGFloat(width) / CGFloat(height)
    }
}

struct MangaPage: Sendable {
    let mangas: [SManga]
    let hasNextPage: Bool
}

struct SourceInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let lang: String
    let isJSPlugin: Bool
}

struct CatalogGenre: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    var isTag: Bool = false
}

struct CatalogFilter: Sendable, Equatable {
    enum SortOption: String, CaseIterable, Identifiable, Sendable {
        case popular = "Популярное"
        case latest = "Новые главы"
        case rating = "По рейтингу"
        var id: String { rawValue }
    }

    enum StatusFilter: String, CaseIterable, Identifiable, Sendable {
        case all = "Все"
        case ongoing = "Онгоинг"
        case completed = "Завершена"
        case hiatus = "На паузе"
        var id: String { rawValue }
    }

    enum TypeFilter: String, CaseIterable, Identifiable, Sendable {
        case all = "Все типы"
        case manga = "Манга"
        case manhwa = "Манхва"
        case manhua = "Маньхуа"
        var id: String { rawValue }
    }

    enum LanguageFilter: String, CaseIterable, Identifiable, Sendable {
        case russian = "Русский"
        case english = "English"
        case japanese = "日本語"
        case all = "Все языки"
        var id: String { rawValue }
    }

    var sort: SortOption = .popular
    var status: StatusFilter = .all
    var type: TypeFilter = .all
    var language: LanguageFilter = .russian
    var include18Plus: Bool = true
    var selectedGenreIds: Set<String> = []
    var selectedTagIds: Set<String> = []

    var isDefault: Bool {
        status == .all &&
        type == .all &&
        language == .russian &&
        include18Plus &&
        sort == .popular &&
        selectedGenreIds.isEmpty &&
        selectedTagIds.isEmpty
    }
}
