import SwiftUI

struct MoreView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        NavigationStack {
            Form {
                Section("Внешний вид") {
                    Picker("Тема", selection: Binding(
                        get: { appState.themeMode },
                        set: { appState.themeMode = $0 }
                    )) {
                        ForEach(AppThemeMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Toggle("Показывать счётчик непрочитанных", isOn: $appState.showUnreadBadge)
                    Stepper("Колонок в библиотеке: \(appState.libraryColumnsCount)", value: $appState.libraryColumnsCount, in: 2...5)
                }

                Section("Ридер") {
                    Picker("Режим чтения по умолчанию", selection: Binding(
                        get: { appState.defaultReadingMode },
                        set: { appState.defaultReadingMode = $0 }
                    )) {
                        ForEach(ReadingMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Toggle("Не выключать экран при чтении", isOn: $appState.keepScreenOnInReader)
                }

                Section("Уведомления") {
                    Toggle("Уведомлять о новых главах", isOn: Binding(
                        get: { appState.notificationsEnabled },
                        set: { enabled in
                            if enabled {
                                Task {
                                    let granted = await NotificationManager.shared.requestAuthorization()
                                    appState.notificationsEnabled = granted
                                }
                            } else {
                                appState.notificationsEnabled = false
                            }
                        }
                    ))
                }

                Section("Перенос и бэкап") {
                    NavigationLink {
                        MangaLibImportView()
                    } label: {
                        Label("Импорт библиотеки с MangaLib", systemImage: "square.and.arrow.down")
                    }
                }

                Section("Локальные файлы") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Путь для локальной манги")
                            .font(.subheadline)
                        Text(LocalMangaSource.localDirectoryURL.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }

                Section("О приложении") {
                    LabeledContent("Проект", value: "Mihon for iOS (MVP)")
                    LabeledContent("Версия", value: "0.1.0")
                    Link("Оригинальный Mihon (GitHub)", destination: URL(string: "https://github.com/mihonapp/mihon")!)
                }
            }
            .navigationTitle("Ещё")
        }
    }
}
