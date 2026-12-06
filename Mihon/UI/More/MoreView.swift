import SwiftUI

struct MoreView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var downloadManager = DownloadManager.shared
    @State private var copiedSourceURL = false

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

                Section("Офлайн-загрузки и файлы") {
                    LabeledContent("Скачано глав", value: "\(downloadManager.downloadedChapterKeys.count)")
                    LabeledContent("Занято места", value: downloadManager.totalDownloadedSizeString())

                    if !downloadManager.downloadedChapterKeys.isEmpty {
                        Button("Удалить все скачанные главы", role: .destructive) {
                            downloadManager.clearAllDownloads()
                        }
                    }

                    Button("Очистить кэш обложек", role: .destructive) {
                        Task {
                            await ImageCache.shared.clearCoverCache()
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Путь для локальной манги")
                            .font(.subheadline)
                        Text(LocalMangaSource.localDirectoryURL.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }

                Section("О приложении и автообновления") {
                    LabeledContent("Проект", value: "Mihon for iOS")
                    LabeledContent("Версия", value: updater.currentVersion)

                    Button {
                        Task { await updater.checkForUpdates() }
                    } label: {
                        HStack {
                            Label("Проверить обновления", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if updater.isChecking {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(updater.isChecking)

                    if let status = updater.statusMessage {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(updater.latestRelease != nil ? .green : .secondary)
                    }

                    if let release = updater.latestRelease {
                        if let trollURL = release.trollStoreInstallURL {
                            Link(destination: trollURL) {
                                Label("Обновить через TrollStore (\(release.tagName))", systemImage: "arrow.down.app.fill")
                            }
                        }
                        if let url = URL(string: release.ipaDownloadUrl ?? release.htmlUrl) {
                            Link("Скачать \(release.tagName) (.ipa)", destination: url)
                        }
                    }

                    if let latestTroll = AppUpdater.latestTrollStoreURL {
                        Link(destination: latestTroll) {
                            Label("Установить последний билд в TrollStore", systemImage: "arrow.down.app")
                        }
                    }

                    Link("Все релизы (GitHub Releases)", destination: AppUpdater.releasesPageURL)
                    Link("Сборки в GitHub Actions", destination: AppUpdater.actionsPageURL)

                    if let altURL = AppUpdater.addToAltStoreURL {
                        Link(destination: altURL) {
                            Label("Добавить источник в AltStore", systemImage: "plus.app")
                        }
                    }

                    if let sideURL = AppUpdater.addToSideStoreURL {
                        Link(destination: sideURL) {
                            Label("Добавить источник в SideStore", systemImage: "plus.app.fill")
                        }
                    }

                    Button {
                        UIPasteboard.general.string = AppUpdater.altStoreSourceURL
                        copiedSourceURL = true
                    } label: {
                        Label(
                            copiedSourceURL ? "Ссылка скопирована!" : "Скопировать ссылку источника (JSON)",
                            systemImage: copiedSourceURL ? "checkmark" : "doc.on.doc"
                        )
                    }

                    Link("Оригинальный Mihon (GitHub)", destination: URL(string: "https://github.com/mihonapp/mihon")!)
                }
            }
            .navigationTitle("Ещё")
        }
    }
}
