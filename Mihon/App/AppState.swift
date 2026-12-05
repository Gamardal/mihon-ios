import SwiftUI

enum AppThemeMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Системная"
        case .light: return "Светлая"
        case .dark: return "Тёмная"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    @AppStorage("appThemeMode") var themeModeRaw: String = AppThemeMode.system.rawValue
    @AppStorage("defaultReadingMode") var defaultReadingModeRaw: String = ReadingMode.rightToLeft.rawValue
    @AppStorage("libraryColumnsCount") var libraryColumnsCount: Int = 3
    @AppStorage("showUnreadBadge") var showUnreadBadge: Bool = true
    @AppStorage("keepScreenOnInReader") var keepScreenOnInReader: Bool = true
    @AppStorage("notificationsEnabled") var notificationsEnabled: Bool = false
    @AppStorage("lastAutoRefreshTimestamp") var lastAutoRefreshTimestamp: Double = 0

    @Published var selectedTab: AppTab = .library

    var themeMode: AppThemeMode {
        get { AppThemeMode(rawValue: themeModeRaw) ?? .system }
        set {
            themeModeRaw = newValue.rawValue
            objectWillChange.send()
        }
    }

    var defaultReadingMode: ReadingMode {
        get { ReadingMode(rawValue: defaultReadingModeRaw) ?? .rightToLeft }
        set {
            defaultReadingModeRaw = newValue.rawValue
            objectWillChange.send()
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch themeMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AppTab: Hashable {
    case library
    case updates
    case history
    case browse
    case more
}
