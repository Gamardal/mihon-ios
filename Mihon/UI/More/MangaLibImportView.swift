import SwiftUI

struct MangaLibImportView: View {
    @EnvironmentObject private var database: DatabaseStore

    enum BookmarkCategory: Int, CaseIterable, Identifiable {
        case all = 0
        case reading = 1
        case planned = 2
        case dropped = 3
        case completed = 4
        case favorites = 5

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .all: return "Все закладки"
            case .reading: return "Читаю"
            case .planned: return "В планах"
            case .dropped: return "Брошено"
            case .completed: return "Прочитано"
            case .favorites: return "Любимое"
            }
        }
    }

    @State private var userIdInput = ""
    @State private var bearerToken = ""
    @State private var selectedCategory: BookmarkCategory = .all
    @State private var isImporting = false
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                TextField("ID или ссылка на профиль MangaLib", text: $userIdInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Picker("Категория", selection: $selectedCategory) {
                    ForEach(BookmarkCategory.allCases) { category in
                        Text(category.title).tag(category)
                    }
                }
            } header: {
                Text("Профиль MangaLib")
            } footer: {
                Text("Например: 123456 или https://mangalib.me/ru/user/123456. При выборе «Все закладки» тайтлы автоматически разложатся по категориям (Читаю, В планах, Прочитано и т.д.).")
            }

            Section {
                SecureField("Bearer-токен (необязательно)", text: $bearerToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Для закрытого профиля")
            } footer: {
                Text("Нужен только если ваши закладки скрыты. Можно оставить пустым.")
            }

            Section {
                Button {
                    Task { await runImport() }
                } label: {
                    HStack {
                        Spacer()
                        if isImporting {
                            ProgressView()
                                .padding(.trailing, 6)
                            Text("Импортируем…")
                        } else {
                            Label("Импортировать в библиотеку", systemImage: "square.and.arrow.down")
                        }
                        Spacer()
                    }
                }
                .disabled(isImporting || userIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let resultMessage {
                Section("Готово") {
                    Text(resultMessage)
                        .foregroundStyle(.green)
                }
            }

            if let errorMessage {
                Section("Ошибка") {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Импорт с MangaLib")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func runImport() async {
        isImporting = true
        resultMessage = nil
        errorMessage = nil
        defer { isImporting = false }

        do {
            let source = (SourceManager.shared.source(for: "mangalib") as? MangaLibSource) ?? MangaLibSource()
            let fetched = try await source.fetchUserBookmarks(
                userIdInput: userIdInput,
                status: selectedCategory.rawValue,
                bearerToken: bearerToken.isEmpty ? nil : bearerToken
            )
            let added = database.importToLibrary(fetched)
            resultMessage = "Найдено закладок: \(fetched.count). Добавлено новых в библиотеку: \(added)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
