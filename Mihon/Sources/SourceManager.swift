import Foundation

@MainActor
final class SourceManager: ObservableObject {
    static let shared = SourceManager()

    @Published private(set) var sources: [any MangaSource] = []

    private let builtInSources: [any MangaSource] = [
        MangaLibSource(),
        ReMangaSource(),
        DesuSource(),
        SenkuroSource(),
        SenkuroSource(
            id: "senkognito",
            name: "Senkognito (18+)",
            endpointURL: "https://api.senkognito.com/graphql"
        ),
        HitomiSource(),
        NHentaiSource(),
        GroupleWebSource(
            id: "seimanga",
            name: "SeiManga (18+ / WebView)",
            baseURL: "https://1.seimanga.me"
        ),
        GroupleWebSource(
            id: "selfmanga",
            name: "SelfManga (WebView)",
            baseURL: "https://1.selfmanga.live"
        ),
        MangaBuffSource(),
        MangaDexSource(),
        LocalMangaSource()
    ]

    private init() {
        sources = builtInSources
    }

    func reloadPlugins(from database: DatabaseStore) {
        let jsSources = database.plugins
            .filter { $0.isEnabled }
            .map { JSSourceRuntime(plugin: $0) }
        sources = builtInSources + jsSources
    }

    func source(for id: String) -> (any MangaSource)? {
        sources.first { $0.id == id }
    }

    static let sampleJSPluginTemplate: String = """
    // Пример JS-расширения для Mihon iOS (JavaScriptCore)
    // Доступна синхронная функция httpGet(url, headers)

    function getPopular(page) {
      return {
        mangas: [
          {
            url: "sample-1",
            title: "Демо-манга (JS-плагин)",
            author: "JS Runtime",
            description: "Тестовая запись из JavaScriptCore плагина.",
            genres: ["Экшен", "Демо"],
            status: 1,
            thumbnailUrl: ""
          }
        ],
        hasNextPage: false
      };
    }

    function getLatest(page) {
      return getPopular(page);
    }

    function searchManga(page, query) {
      var res = getPopular(page);
      res.mangas = res.mangas.filter(function(m) {
        return m.title.toLowerCase().indexOf(query.toLowerCase()) !== -1;
      });
      return res;
    }

    function getMangaDetails(url) {
      return getPopular(1).mangas[0];
    }

    function getChapterList(url) {
      return [
        { url: "ch-1", name: "Глава 1 — Начало", chapterNumber: 1 }
      ];
    }

    function getPageList(chapterUrl) {
      return [
        "https://via.placeholder.com/800x1200.png?text=Mihon+iOS+Page+1",
        "https://via.placeholder.com/800x1200.png?text=Mihon+iOS+Page+2"
      ];
    }
    """
}
