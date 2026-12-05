# Mihon for iOS (Swift / SwiftUI MVP)

Нативный порт ключевых возможностей [Mihon](https://github.com/mihonapp/mihon) на iOS (**iOS 16.0+**), написанный на **Swift**, **SwiftUI** и **JavaScriptCore**.

## Что реализовано

- **Библиотека (`LibraryView`)**: сетка манги с настраиваемым числом колонок (2–5), поиском, фильтром по непрочитанным и бейджами.
- **Каталог (`BrowseView` / `SourceCatalogView`)**:
  - Встроенный источник **MangaDex** (API v5: популярное, новинки, поиск, карточка, главы, страницы).
  - **Локальный источник (`LocalMangaSource`)**: чтение папок с изображениями из `Documents/Mihon/Local/`.
  - **JS-плагины (`JSSourceRuntime`)**: выполнение пользовательских источников на `JavaScriptCore` с проброшенной функцией `httpGet(url, headers)` и встроенным редактором плагинов.
- **Карточка манги (`MangaDetailView`)**: обложка, метаданные, теги, добавление/удаление из библиотеки, список глав со свайп-отметкой прочитанного и кнопкой «Продолжить».
- **Ридер (`ReaderView`)**:
  - 3 режима: слева направо (`ltr`), справа налево (`rtl`), вертикальный вебтун (`webtoon`).
  - Масштабирование (pinch-to-zoom и двойной тап), HUD с переключением глав и слайдером страниц.
  - Автосохранение прогресса и запись в историю.
- **Обновления (`UpdatesView`)** и **История (`HistoryView`)** на базе `SwiftData`.
- **Настройки (`MoreView`)**: тема (системная / светлая / тёмная), режим чтения по умолчанию, управление экраном в ридере.

## Сборка без Mac и Xcode (через GitHub Actions + Windows)

В проект добавлен готовый workflow [build-ios.yml](.github/workflows/build-ios.yml), который бесплатно собирает `.ipa` на облачных серверах GitHub (macOS):

1. Создайте репозиторий на GitHub и загрузите туда содержимое этой папки (`git init`, `git add .`, `git commit -m "init"`, `git push`).
2. Откройте вкладку **Actions** в репозитории на GitHub и дождитесь завершения задачи **Build iOS IPA** (или запустите её вручную через **Run workflow**).
3. Скачайте артефакт **Mihon-iOS16-IPA** — внутри будет файл `Mihon-unsigned.ipa`.
4. Установите `Mihon-unsigned.ipa` на iPhone с Windows:
   - Через **Sideloadly** или **AltStore** (подключаете iPhone по кабелю, вводите Apple ID, программа сама подпишет и установит `.ipa`).
   - Либо через **TrollStore**, если ваша версия iOS 16 его поддерживает (тогда приложение не нужно переподписывать каждые 7 дней).

## Как собрать локально на macOS

> Проект сгенерирован для XcodeGen и требует macOS + Xcode 15+ (iOS 16.0+ SDK).

1. Установите [XcodeGen](https://github.com/yonaskolb/XcodeGen), если он ещё не установлен:
   ```bash
   brew install xcodegen
   ```
2. В корне проекта выполните:
   ```bash
   xcodegen generate
   open Mihon.xcodeproj
   ```
3. Выберите симулятор iPhone (iOS 17+) или реальное устройство и нажмите **Run (⌘R)**.

## Контракт JS-плагинов

JS-плагин должен определять функции:
- `getPopular(page)` -> `{ mangas: [...], hasNextPage: bool }`
- `getLatest(page)` -> `{ mangas: [...], hasNextPage: bool }`
- `searchManga(page, query)` -> `{ mangas: [...], hasNextPage: bool }`
- `getMangaDetails(url)` -> объект манги
- `getChapterList(url)` -> `[{ url, name, chapterNumber, scanlator? }]`
- `getPageList(chapterUrl)` -> `[string | { imageUrl, headers? }]`
