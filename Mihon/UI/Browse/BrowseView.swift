import SwiftUI

struct BrowseView: View {
    @ObservedObject private var sourceManager = SourceManager.shared
    @EnvironmentObject private var database: DatabaseStore

    @State private var showingPluginEditor = false
    @State private var showingURLImporter = false

    var body: some View {
        NavigationStack {
            List {
                Section("Источники") {
                    ForEach(sourceManager.sources, id: \.id) { source in
                        NavigationLink {
                            SourceCatalogView(source: source)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: source.isJSPlugin ? "puzzlepiece.extension" : "globe")
                                    .font(.title3)
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 28)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.name)
                                        .font(.body.weight(.medium))
                                    Text(source.lang.uppercased() + (source.isJSPlugin ? " • JS" : ""))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("JS-расширения (JavaScriptCore)") {
                    if database.plugins.isEmpty {
                        Text("Нет установленных JS-плагинов")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(database.plugins) { plugin in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(plugin.name)
                                        .font(.body)
                                    Text("v\(plugin.version) • \(plugin.lang)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { plugin.isEnabled },
                                    set: { newValue in
                                        database.setPluginEnabled(pluginId: plugin.pluginId, isEnabled: newValue)
                                        sourceManager.reloadPlugins(from: database)
                                    }
                                ))
                                .labelsHidden()
                            }
                        }
                        .onDelete(perform: deletePlugins)
                    }

                    Button {
                        showingURLImporter = true
                    } label: {
                        Label("Установить плагин / репозиторий по URL", systemImage: "link.badge.plus")
                    }

                    Button {
                        showingPluginEditor = true
                    } label: {
                        Label("Добавить JS-плагин вручную", systemImage: "plus.circle")
                    }
                }
            }
            .navigationTitle("Каталог")
            .sheet(isPresented: $showingPluginEditor) {
                JSPluginEditorView()
            }
            .sheet(isPresented: $showingURLImporter) {
                JSPluginURLImportView()
            }
        }
    }

    private func deletePlugins(at offsets: IndexSet) {
        database.deletePlugins(at: offsets)
        sourceManager.reloadPlugins(from: database)
    }
}

struct SourceCatalogView: View {
    let source: any MangaSource

    enum BrowseMode: String, CaseIterable, Identifiable {
        case popular = "Популярное"
        case latest = "Новое"
        var id: String { rawValue }
    }

    @State private var mode: BrowseMode = .popular
    @State private var filter = CatalogFilter()
    @State private var showingFilterSheet = false
    @State private var showingWebLogin = false
    @State private var searchQuery = ""
    @State private var mangas: [SManga] = []
    @State private var currentPage = 1
    @State private var hasNextPage = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var isSyncingMode = false
    @State private var fetchTask: Task<Void, Never>?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 0) {
            Picker("Режим", selection: $mode) {
                ForEach(BrowseMode.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .onChange(of: mode) { newMode in
                guard !isSyncingMode else { return }
                filter.sort = (newMode == .popular) ? .popular : .latest
                scheduleReload()
            }

            if !filter.isDefault || source.id == "hitomi" || source.id == "nhentai" {
                activeFilterSummaryBar
            }

            if let errorMessage {
                EmptyStateView(
                    title: "Ошибка загрузки",
                    systemImage: "exclamationmark.triangle",
                    description: errorMessage,
                    actionTitle: "Повторить"
                ) {
                    Task { await reload() }
                }
            } else if mangas.isEmpty && isLoading {
                Spacer()
                ProgressView("Загрузка каталога…")
                Spacer()
            } else if mangas.isEmpty {
                EmptyStateView(
                    title: "Ничего не найдено",
                    systemImage: "magnifyingglass"
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(mangas) { manga in
                            NavigationLink {
                                MangaDetailView(sManga: manga)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    MangaCoverView(urlString: manga.thumbnailUrl)
                                    Text(manga.title)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                        .foregroundStyle(.primary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding()

                    if hasNextPage {
                        Button {
                            Task { await loadNextPage() }
                        } label: {
                            if isLoading {
                                ProgressView()
                            } else {
                                Text("Загрузить ещё")
                            }
                        }
                        .buttonStyle(.bordered)
                        .padding(.bottom, 20)
                    }
                }
            }
        }
        .navigationTitle(source.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if source.id == "seimanga" || source.id == "selfmanga" {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingWebLogin = true
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                }
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showingFilterSheet = true
                } label: {
                    Image(systemName: filter.isDefault ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
            }
        }
        .sheet(isPresented: $showingWebLogin) {
            let loginURL = source.id == "seimanga"
                ? URL(string: "https://1.seimanga.me/")!
                : URL(string: "https://1.selfmanga.live/")!
            WebLoginView(
                title: "Вход в \(source.name)",
                url: loginURL
            ) { _, _ in
                Task { await reload() }
            }
        }
        .sheet(isPresented: $showingFilterSheet) {
            CatalogFilterSheet(source: source, initialFilter: filter) { appliedFilter in
                filter = appliedFilter
                isSyncingMode = true
                mode = (appliedFilter.sort == .latest) ? .latest : .popular
                isSyncingMode = false
                scheduleReload()
            }
        }
        .searchable(text: $searchQuery, prompt: "Поиск в \(source.name)")
        .onSubmit(of: .search) {
            scheduleReload()
        }
        .onChange(of: searchQuery) { newValue in
            if newValue.isEmpty {
                scheduleReload()
            }
        }
        .task {
            if mangas.isEmpty {
                scheduleReload()
            }
        }
        .onDisappear {
            fetchTask?.cancel()
        }
    }

    private func scheduleReload() {
        fetchTask?.cancel()
        fetchTask = Task {
            await reload()
        }
    }

    private func reload() async {
        currentPage = 1
        mangas = []
        await fetch(page: 1, append: false)
    }

    private func loadNextPage() async {
        guard !isLoading, hasNextPage else { return }
        await fetch(page: currentPage + 1, append: true)
    }

    private func fetch(page: Int, append: Bool) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let result = try await source.fetchFilteredManga(
                page: page,
                query: searchQuery,
                filter: filter
            )
            guard !Task.isCancelled else { return }

            if append {
                mangas.append(contentsOf: result.mangas)
            } else {
                mangas = result.mangas
            }
            currentPage = page
            hasNextPage = result.hasNextPage
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private var activeFilterSummaryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                summaryChip(text: "Язык: \(filter.language.rawValue)")
                if filter.sort != .popular {
                    summaryChip(text: "Сорт: \(filter.sort.rawValue)")
                }
                if filter.status != .all {
                    summaryChip(text: "Статус: \(filter.status.rawValue)")
                }
                if filter.type != .all {
                    summaryChip(text: "Тип: \(filter.type.rawValue)")
                }
                if !filter.include18Plus {
                    summaryChip(text: "Без 18+")
                }
                ForEach(filter.selectedGenreIds.sorted(), id: \.self) { gid in
                    Button {
                        filter.selectedGenreIds.remove(gid)
                        Task { await reload() }
                    } label: {
                        HStack(spacing: 4) {
                            Text(gid)
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                        }
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(filter.selectedTagIds.sorted(), id: \.self) { tid in
                    Button {
                        filter.selectedTagIds.remove(tid)
                        Task { await reload() }
                    } label: {
                        HStack(spacing: 4) {
                            Text("#\(tid)")
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                        }
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }
                if !filter.isDefault {
                    Button("Сбросить") {
                        filter = CatalogFilter()
                        mode = .popular
                        Task { await reload() }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 6)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    private func summaryChip(text: String) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color(.secondarySystemFill), in: Capsule())
            .foregroundStyle(.secondary)
    }
}

struct CatalogFilterSheet: View {
    let source: any MangaSource
    @Environment(\.dismiss) private var dismiss
    let onApply: (CatalogFilter) -> Void

    @State private var filter: CatalogFilter
    @State private var genres: [CatalogGenre] = []
    @State private var genreSearch = ""
    @State private var isLoadingGenres = false

    init(source: any MangaSource, initialFilter: CatalogFilter, onApply: @escaping (CatalogFilter) -> Void) {
        self.source = source
        self._filter = State(initialValue: initialFilter)
        self.onApply = onApply
    }

    private var filteredGenres: [CatalogGenre] {
        let trimmed = genreSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return genres }
        return genres.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !filter.selectedGenreIds.isEmpty || !filter.selectedTagIds.isEmpty {
                    Section("Выбранные жанры и теги") {
                        ForEach(filter.selectedGenreIds.sorted(), id: \.self) { gid in
                            let title = genres.first(where: { $0.id == gid && !$0.isTag })?.name ?? gid
                            Button {
                                filter.selectedGenreIds.remove(gid)
                            } label: {
                                HStack {
                                    Text(title)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        ForEach(filter.selectedTagIds.sorted(), id: \.self) { tid in
                            let title = genres.first(where: { $0.id == tid && $0.isTag })?.name ?? tid
                            Button {
                                filter.selectedTagIds.remove(tid)
                            } label: {
                                HStack {
                                    Text("\(title) (тег)")
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Section("Сортировка") {
                    Picker("Сортировка", selection: $filter.sort) {
                        ForEach(CatalogFilter.SortOption.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section("Статус и тип") {
                    Picker("Статус", selection: $filter.status) {
                        ForEach(CatalogFilter.StatusFilter.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }

                    Picker("Тип", selection: $filter.type) {
                        ForEach(CatalogFilter.TypeFilter.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }

                    Picker("Язык", selection: $filter.language) {
                        ForEach(CatalogFilter.LanguageFilter.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                }

                Section("Контент") {
                    Toggle("Показывать 18+ (если поддерживается)", isOn: $filter.include18Plus)
                }

                if isLoadingGenres {
                    Section("Жанры и теги") {
                        HStack {
                            ProgressView()
                                .padding(.trailing, 8)
                            Text("Загрузка жанров…")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if !genres.isEmpty {
                    let selectedCount = filter.selectedGenreIds.count + filter.selectedTagIds.count
                    Section("Жанры и теги (\(selectedCount) выбрано)") {
                        TextField("Поиск жанра или тега…", text: $genreSearch)
                            .textInputAutocapitalization(.never)

                        let trimmedSearch = genreSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if !trimmedSearch.isEmpty && !genres.contains(where: { $0.id.lowercased() == trimmedSearch || $0.name.lowercased() == trimmedSearch }) {
                            Button {
                                filter.selectedGenreIds.insert(trimmedSearch)
                                onApply(filter)
                                dismiss()
                            } label: {
                                Label("Искать по тегу «\(trimmedSearch)»", systemImage: "tag.fill")
                            }
                        }

                        ForEach(filteredGenres) { genre in
                            let isSelected = genre.isTag
                                ? filter.selectedTagIds.contains(genre.id)
                                : filter.selectedGenreIds.contains(genre.id)

                            Button {
                                if genre.isTag {
                                    if isSelected {
                                        filter.selectedTagIds.remove(genre.id)
                                    } else {
                                        filter.selectedTagIds.insert(genre.id)
                                    }
                                } else {
                                    if isSelected {
                                        filter.selectedGenreIds.remove(genre.id)
                                    } else {
                                        filter.selectedGenreIds.insert(genre.id)
                                    }
                                }
                            } label: {
                                HStack {
                                    Text(genre.name)
                                        .foregroundStyle(.primary)
                                    if genre.isTag {
                                        Text("тег")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                        }
                    }
                }

                Section {
                    Button("Сбросить фильтры", role: .destructive) {
                        filter = CatalogFilter()
                    }
                }
            }
            .navigationTitle("Фильтры")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Применить") {
                        onApply(filter)
                        dismiss()
                    }
                }
            }
            .task {
                isLoadingGenres = true
                genres = await source.fetchAvailableGenres()
                isLoadingGenres = false
            }
        }
    }
}

struct JSPluginEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var database: DatabaseStore

    @State private var pluginId = "custom-js-\(Int.random(in: 100...999))"
    @State private var name = "Мой JS-источник"
    @State private var lang = "ru"
    @State private var scriptCode = SourceManager.sampleJSPluginTemplate

    var body: some View {
        NavigationStack {
            Form {
                Section("Метаданные") {
                    TextField("ID плагина", text: $pluginId)
                        .textInputAutocapitalization(.never)
                    TextField("Название", text: $name)
                    TextField("Язык (ru/en/multi)", text: $lang)
                        .textInputAutocapitalization(.never)
                }

                Section("JavaScript-код") {
                    TextEditor(text: $scriptCode)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 260)
                }
            }
            .navigationTitle("Новый JS-плагин")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        let plugin = InstalledPluginRecord(
                            pluginId: pluginId,
                            name: name,
                            lang: lang,
                            version: "1.0.0",
                            scriptCode: scriptCode,
                            isEnabled: true,
                            installedAt: Date()
                        )
                        database.addPlugin(plugin)
                        SourceManager.shared.reloadPlugins(from: database)
                        dismiss()
                    }
                    .disabled(pluginId.isEmpty || name.isEmpty || scriptCode.isEmpty)
                }
            }
        }
    }
}

struct JSPluginURLImportView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var database: DatabaseStore

    @State private var urlString = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://example.com/plugins.json или plugin.js", text: $urlString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text("Ссылка на плагин или репозиторий")
                } footer: {
                    Text("Поддерживаются прямые ссылки на .js файлы плагинов и .json списки репозиториев.")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle("Импорт по URL")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await installFromURL() }
                    } label: {
                        if isLoading {
                            ProgressView()
                        } else {
                            Text("Установить")
                        }
                    }
                    .disabled(isLoading || urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func installFromURL() async {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            errorMessage = "Некорректный URL."
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                errorMessage = "Сервер вернул HTTP \(http.statusCode)."
                return
            }
            if let repoEntries = try? JSONDecoder().decode([JSRepoEntry].self, from: data) {
                for entry in repoEntries {
                    guard let scriptURL = URL(string: entry.url) else { continue }
                    let (scriptData, scriptResp) = try await URLSession.shared.data(from: scriptURL)
                    if let http = scriptResp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        continue
                    }
                    guard let code = String(data: scriptData, encoding: .utf8) else { continue }
                    database.addPlugin(InstalledPluginRecord(
                        pluginId: entry.id,
                        name: entry.name,
                        lang: entry.lang ?? "ru",
                        version: entry.version ?? "1.0.0",
                        scriptCode: code,
                        isEnabled: true,
                        installedAt: Date()
                    ))
                }
            } else if let scriptCode = String(data: data, encoding: .utf8), !scriptCode.isEmpty {
                let id = extractMeta(key: "@id", from: scriptCode) ?? url.deletingPathExtension().lastPathComponent
                let name = extractMeta(key: "@name", from: scriptCode) ?? id
                let lang = extractMeta(key: "@lang", from: scriptCode) ?? "ru"
                let version = extractMeta(key: "@version", from: scriptCode) ?? "1.0.0"

                database.addPlugin(InstalledPluginRecord(
                    pluginId: id,
                    name: name,
                    lang: lang,
                    version: version,
                    scriptCode: scriptCode,
                    isEnabled: true,
                    installedAt: Date()
                ))
            } else {
                errorMessage = "Не удалось прочитать файл плагина."
                return
            }

            SourceManager.shared.reloadPlugins(from: database)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func extractMeta(key: String, from script: String) -> String? {
        for line in script.split(separator: "\n").prefix(20) {
            let str = line.trimmingCharacters(in: .whitespaces)
            if let range = str.range(of: key) {
                let value = str[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { return value }
            }
        }
        return nil
    }
}

private struct JSRepoEntry: Decodable {
    let id: String
    let name: String
    let lang: String?
    let version: String?
    let url: String
}
