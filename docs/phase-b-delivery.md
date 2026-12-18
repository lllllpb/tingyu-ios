# 阶段 B 交付：书库重构（B1–B5）

> 执行：DeepSeek · 2026-12-18
> 基线：阶段 A 已验收通过（未 commit / push）；本阶段在现有工作区之上直接实现 B1–B5
> 架构依据：`docs/architecture-decision.md`（ADR-001 v1.1）、`docs/phase-a-delivery.md`

## 1. 新增 / 修改文件清单

### 新增（6 个 Swift 文件）

| 文件 | 内容 |
|---|---|
| `ios/TingShu/Models/LibraryModels.swift` | `CoverSource`（directory/baike/sogou/bing/vector）、`LibraryRoot`（id/sourceId/dirId/dirPath/displayName/maxDepth=4/lastScannedAt + `normalizedDirId`/`makeId`）、`Book`（稳定 id `"<sourceId>|<dirId>"` + 全部 18 字段）、`LibraryMigration.booksFromMeta`（meta.json → 初始书架，跳过 failed/无来源） |
| `ios/TingShu/Network/LibraryScanner.swift` | `DirectoryListing` 协议 + `MediaResolver` 适配；`ScanProgress(scannedDirs, foundBooks, currentPath)`；`LibraryScanResult(books, scannedDirs, failures, coverItems)`；递归叶子扫描（`maxDepth`、`visited` 防环、`Task.isCancelled`、杂项目录过滤、叶子收拢一书）；`merge(scanned:existing:rootId:)` 增量合并 |
| `ios/TingShu/Network/CoverScraper.swift` | 四级封面链（directory → baike → sogou → bing → vector，命中即停、单步 ≤8s 超时、失败静默降级）；`parseSogouImages` / `parseBingImages` / `sanitizeImageURLs` 纯函数；`DirectoryCoverCache`（本地文件书签读取 / 夸克·WebDAV 带鉴权解析下载 → 落 `Application Support/TingShu/library_covers/local-*.img`，file:// 不死链）；`CoverScraper.netSession` 专用无 Cookie 会话（`httpShouldSetCookies=false` + `HTTPRedirectDelegate.shared` 保头重定向，搜狗/必应/目录封面下载共用） |
| `ios/TingShu/App/LibraryService.swift` | `@MainActor` 扫描 + 自动刮削编排：单目录/全量扫描、进度、取消、手动「重新刮削 / 改名重刮（锁定 coverLocked）」、目录封面预取与 CoverLoader 预热 |
| `ios/TingShu/Views/Library/LibraryManageView.swift` | Tab 2「书库」：LibraryRoot 管理（单扫/全扫/进度条/取消/删除确认/书数/上次扫描）、原来源管理（增改删测活 + 点击进 BrowseView）、备份与诊断日志入口 |
| `ios/Tests/LibraryAppStoreTests.swift`（仅 iOS 单测） | 首次启动 meta→books 迁移写盘、removeSource 级联、bindLibraryRoot 去重 + removeLibraryRoot 级联、备份含书库字段 & 兼容阶段 A 旧备份（用例均 `@MainActor`，与 AppStore 主线程隔离一致） |

### 修改（关键文件）

| 文件 | 改动 |
|---|---|
| `Models/AlbumMeta.swift` | 新增 `ScrapeNaming.cleanBookTitle`（剥离 `[完结]`/`【多人有声剧】`/`（播讲：…）`/`《》`、`1-500集`/`全1200回`/`第1-300集`、`MP3/M4A/FLAC/无损/128k` 等）；`parseName`/`nameCandidates` 未动，既有单测全绿 |
| `Models/AlbumMeta.swift` + `Network/BaikeScraper.swift` | `ScrapeResult`/`BaikeHit` 增 `Sendable`；`BaikeScraper` 增 `timeout` 参数（默认 15s 保持原行为，封面链用 8s）与候选循环整体 deadline；`scrapeWithCandidates` 返回 `BaikeHit?`（属性名不变，MediaResolver 兼容） |
| `Network/LocalFolderClient.swift` | 新增 `readFileData(at:bookmarks:)`（先直读再书签 security-scoped 读取），供目录封面落本地缓存 |
| `Network/MediaResolver.swift` | 声明 `@unchecked Sendable`（注入 CoverScraper 闭包无告警） |
| `Storage/PersistenceStore.swift` | `Name.libraryRoots = "library_roots.json"`、`Name.books = "books.json"` |
| `Storage/AppStore.swift` | `@Published libraryRoots/books`；首次无 books.json 从非 failed meta 迁移并写盘；`bindLibraryRoot`（同源同目录去重）、`removeLibraryRoot`、`applyScan`（调 `LibraryScanner.merge` + 更新 lastScannedAt）、`updateBook`/`removeBook`、`book(id:)`/`libraryRoot(id:)`；`removeSource` 级联清理 roots + books；备份载荷/导入/摘要纳入书库 |
| `Storage/BackupManager.swift` | `BackupPayload` 新增可选 `libraryRoots` / `books`（兼容旧备份）；`ImportSummary` 新增 `libraryRoots` / `books` 计数 |
| `Storage/AudioCacheManager.swift` | 封面磁盘 LRU 上限 `24 → 200`（注释同步）；`PlayerSheets.swift` 缓存管理副标题同步 |
| `App/AppRouter.swift` | 新增 `selectedTab`（0 书架 / 1 书库）与 `openShelfTab`/`openLibraryTab` |
| `App/AppEnvironment.swift` | 装配 `LibraryService`（`supportRoot: persistence.root`）并暴露 `env.library` |
| `App/TingShuApp.swift` | RootView 改双 Tab（默认 Tab 1「书架」）；保留 `NavigationStack(path:)` 推入 BrowseView/PlayerView 与 `MiniPlayerBar`（根 Tab 时上移避开 TabBar）；注入 `library` |
| `Views/Home/HomeView.swift` | 重构为「书架」：标题 + 书籍数 + 本地搜索 + 刷新书库 + 主题切换；保留 `ContinueHero`；3 列 `LazyVGrid` 一书一封（封面 + 书名 + 作者/集数 + 进度条）；长按菜单改名重刮 / 重新刮削 / 查看目录 / 移出书架；点击进 BrowseView；空书架引导去「书库」；扫描/刮削进度卡片 + 取消；`continueInfo` 封面优先按 `Book.makeId(sourceId:dirId:)` 读取 `Book.coverURL`（根目录补 sourceId 候选），未迁移/无书时回退 `AlbumMeta.cover` |
| `Views/Browse/BrowseView.swift` | 工具栏新增「设为书库目录」（`folder.badge.plus`）：绑定当前目录为 LibraryRoot → 立即扫描 + 自动刮削 |
| `Views/Theme/CoverLoader.swift` | 注释 24 → 200 张 LRU |
| `Views/Player/PlayerSheets.swift` | 缓存管理副标题 200 张；备份预览行显示书库/书数量 |

## 2. 需求逐项对照

### B1 数据模型与持久化
- `LibraryRoot` / `Book` 字段与派单逐一对应；`Book.id = "\(sourceId)|\(dirId)"` 与 `AlbumMeta.key` 一致（单测断言 `Book.makeId == AlbumMeta.key`）。根目录统一用 `dirId = sourceId`（`MediaResolver.normalizeDirId` 会归一为空串，BrowseView 也把 `dirId == src.id` 视作根），因此根书 id 也匹配旧 `meta` 根键 `"srcId|srcId"`。
- `PersistenceStore.Name.libraryRoots/books` + AppStore CRUD；首次 `books.json` 不存在时 `LibraryMigration.booksFromMeta` 迁移（跳过 `failed == true`、无对应来源、空名；`coverFrom == "folder"` → `.directory`，其他有封面 → `.baike`，无图 → `.vector`），并立即写盘（此后不再迁移）。
- `removeSource` 同步清 `libraryRoots`（sourceId）与 `books`（sourceId），并落盘。
- `BackupPayload` 增可选 `libraryRoots/books`（旧备份仍可解码，缺字段按空处理）；merge 时 roots 按 id 去重、books 保留 locked / scrapedAt 更新者；replace 覆盖。

### B2 递归叶子目录扫描
- `DirectoryListing` 协议 + `MediaResolver: DirectoryListing`；Linux 用 `FakeListing` 假目录树单测。
- 递归规则：忽略 `.` 开头与 `@eaDir`/`__MACOSX`/`Thumbs`/`Covers`/`$RECYCLE.BIN`/`lost+found` 等；当前目录直接含音频（`AudioExt.isAudio`）→ 收拢 1 本，不再下钻，`trackCount` = 音频数、`totalSize` 求和、封面用 `MediaSorter.pickFolderCover`（cover/folder/poster/封面/front 优先，其次首张图片）→ `coverItemId` + `coverItems[book.id]`；无音频有子目录 → 下钻。
- `/音书/有声/我的26岁女房客` 用例：3 层嵌套自动识别为《我的26岁女房客》，`trackCount=10`，封面 `cover.jpg`，杂项目录一次都没被 list。
- `maxDepth` 默认 4（root 深度 0，深度 > maxDepth 不再下钻；叶子检测在深度判断之前）；`visited` 以规范化 dirId 为键（root 及空/`0`/`/`/sourceId 统一 `__root__`）防环；每层入口与子目录循环检查 `Task.isCancelled`；`ScanProgress` 回调。
- `LibraryScanner.merge`：按 Book.id 保留 `scrapedAt > 0` 的已刮削字段；`coverLocked == true` 时 title/author/narrator/desc/coverURL/coverSource/coverItemId/scrapedAt 严格不动（仅更新 trackCount/totalSize/dirPath/folderName/rootId）；移除该 rootId 下已消失孤儿书，保留其他 root 的书。

### B3 书名清洗 + 四级封面链
- `ScrapeNaming.cleanBookTitle` 单测覆盖 `[完结]`、`（播讲：…）`、`《》`、`1-500集`、`全1200回`、`第1-300集`、`MP3/FLAC/无损/128k`、`（精校版）` 等；旧 `parseName`/`nameCandidates` 未改。
- `CoverScraper.scrape(book:candidates:)`：
  1. `directoryProvider` 成功且 URL 合法（http/https/file）→ `.directory`，立即返回；
  2. 否则候选名（清洗书名优先 + `nameCandidates`，或手动 query）调百度百科（`BaikeScraper(timeout: 8)`，整体 deadline）→ 回填 title/author/desc/url；有合法封面 → `.baike` 立即返回；无图继续；
  3. 搜狗（napi searchList → pics HTML 兜底）→ 必应（images/async → images/search?format=rss 兜底），查询 `"<清洗书名> 小说封面"`，纯函数解析 + `sanitizeImageURLs` 过滤非 http(s)、favicon/logo/gif/svg 等；命中即停；
  4. 全失败 → `.vector`（`BookCoverView` 矢量书封）。
- 每步经 `withTaskGroup` 8s 超时竞速（超时取消子任务并静默降级）；网络请求 `timeoutInterval = 8`。
- `DirectoryCoverCache.materialize`：本地 `LocalFolderClient.readFileData`（书签）；夸克/WebDAV 走 `MediaResolver.resolve` 得带鉴权 URL + headers 下载；校验图片魔数（JPEG/PNG/GIF/BMP/WEBP/HEIC）后写 `Application Support/TingShu/library_covers/local-<bookHash>-<dataHash>.img` 并返回 `file://` URL；同一本书旧文件先清理。`Book.coverURL` 存 file://，由 `CoverLoader` 读本地并落 640px 缓存，避免夸克签名链接过期死链。
- `AudioCacheManager.maxCoverFiles = 200`。

### B4 双 Tab 主框架
- `RootView`：`NavigationStack(path:) { TabView(selection: $router.selectedTab) { HomeView (书架, tag 0) / LibraryManageView (书库, tag 1) } }` + 现有 `.navigationDestination`（BrowseView / PlayerView）；`MiniPlayerBar`、`ToastOverlay`、主题、退后台落盘逻辑原样保留，根 Tab 时 `MiniPlayerBar` 底部加 49pt 避让 TabBar；阶段 A 播放代码零改动。
- Tab 1 书架（`HomeView`）：LISTENING ROOM 眉题 + 「书架」+ `N 本书 · M 个来源`、主题/刷新按钮、搜索框（书名/作者/folderName）、扫描/刮削进度卡（含取消）、`ContinueHero`（逻辑沿用）、3 列 `LazyVGrid`、`BookCard`（封面/书名/作者·集数/进度条，进度取自当前队列或最近播放的 `pos` 比例）、长按菜单 4 项、点击 `router.openBrowse` 进章节列表、空书架引导跳「书库」。
  - 刷新书库：roots 空 → 提示并切到「书库」Tab；否则 `library.scanAll()`。
  - 改名重刮：弹窗输入书名 → `library.rescrape(bookId:query:)` → `coverLocked = true`。
  - 重新刮削：`library.rescrape(bookId:)`（保留已锁定的 coverLocked 状态，允许手动更新）。
  - 移出书架：`store.removeBook(id:)`（不动网盘文件）。
- Tab 2 书库（`LibraryManageView`）：标题/统计、进度卡 + 取消、书库目录列表（书数、上次扫描 `MM-dd HH:mm`、来源名/路径、单条扫描、删除确认弹窗、扫描全部）、我的来源（原 HomeView 的 `SourceRow` 迁入，增改删 + 测活在 `SourceEditorSheet` 内，点击进 `BrowseSeed.root`）、工具区（`BackupSheet` / `DiagnosticsSheet`）。
- `BrowseView` 工具栏新增 `folder.badge.plus`「设为书库目录」：绑定（`bindLibraryRoot` 去重）→ `env.library.scan(root:)` → toast。

### B5 验证
见 §3。

## 3. Linux 验证结果（Swift 6.0.3 / Debian 13）

- `swift test`（Foundation-only 核心 24 文件 + Linux 可编译用例）：**Executed 52 tests, with 0 failures (0 unexpected)**（49 个基线 + 3 个阶段 A 复审补丁单测，含 `testErrorDebounceIsPerGeneration`）。
  - 新增 8 个纯逻辑单测：
    - `testLibraryScannerFindsNestedLeafBooksAndIgnoresJunk`（嵌套 3 层 / 音书/有声/我的26岁女房客、杂项目录零 list、trackCount/totalSize/coverItemId/dirPath、ScanProgress）
    - `testLibraryScannerMaxDepthCycleAndCancellation`（maxDepth=2 只扫 3 目录；环回 root/自环不重复；`withUnsafeCurrentTask` 确定性协作取消）
    - `testLibraryScannerMergePreservesScrapedAndLocked`（locked 严格不动、已刮削字段保留、trackCount/dirPath 更新、孤儿删除、其他 root 保留）
    - `testCleanBookTitleStripsNoiseTags`（8 组噪音清洗）
    - `testCoverScraperFourLevelFallbackOrder`（directory 命中即停 / baike 有图 / baike 无图→sogou 空→bing / sogou 命中不调 bing / 全败→vector / coverLocked 零调用）
    - `testCoverScraperParsesSogouAndBingImages`（JSON 转义 `\/`、HTML `&quot;`/`&amp;`、RSS media url；javascript/data/ftp/logo/svg/gif 过滤；`//`→https；去重保序）
    - `testLibraryMigrationFromMetaSkipsFailedAndMapsCoverSource`（failed/无来源跳过、三种 coverSource 映射、排序、Book.id == AlbumMeta.key、根 dirId 归一）
    - `testLibraryPersistenceRoundTrip`（library_roots.json / books.json 原子往返、全部字段保留）
  - 既有阶段 A 的 41 个用例继续全绿（覆盖 MD5/缓存键/续听/片尾/回退/重试阶梯/命名/排序/队列起播定位/夸克 JSON/WebDAV XML+编码/Range/持久化/日志环/音频魔数/坏缓存/诊断格式/ProxyWire/A10 等）。
- 全量 `swiftc -parse`（51 个 Swift 文件，含 SwiftUI/Audio/Tests）：**parse_fail=0**。
- 额外类型检查（Linux，Combine/KeychainHelper/CoverLoader 桩）：`AppStore.swift` + `BackupManager.swift` + `LibraryService.swift` + 24 个核心文件 `swiftc -typecheck -swift-version 5` → **0 error**（验证了新增 CRUD/备份/级联/编排的签名与参数顺序）。
- `Info.plist`：`plistlib` 解析成功，**17 键**、`UIBackgroundModes=['audio']`、`NSAppTransportSecurity={'NSAllowsArbitraryLoads': True}`（未改）。
- 零 `WKWebView`、零新增权限/Entitlements、零三方依赖、未 commit / push。
- SwiftUI 视图（HomeView / LibraryManageView / TingShuApp / BrowseView 改动）本机只能语法解析，iOS SDK 全量编译与模拟器单测（62 个 iOS 用例：CoreLogicTests 58 + LibraryAppStoreTests 4）待 macOS 15 CI 验证。

## 4. 已知取舍 / 待审阅点

1. 四级链按派单「命中即停」：目录封面命中时不再调百度百科，因此该书的 `author/desc` 只来自目录名解析，不会自动补百科简介；若后续希望「目录封面 + 百科元数据」并存，可把 step 2 提前到仅回填元数据（需确认）。
2. `scrapedAt` 记录最近一次刮削尝试（含失败回退 vector），重扫不会反复重试离线书；手动「重新刮削」可强制重试。
3. 扫描对本地源 stale bookmark 的刷新沿用 `MediaResolver.listAll` 内部结果但未回写 `Source.bookmark`（`DirectoryListing` 协议未暴露 `refreshedBookmark`）；本地书签失效时扫描会记录 failure，浏览页仍会按原逻辑刷新书签。
4. 目录封面缓存放 `Application Support/TingShu/library_covers/`（不随 Caches 清理），同一本书只保留最新一份；`CoverLoader` 再按 file:// URL 生成 640px 缓存。
5. 迁移的旧书 `rootId = ""`（不隶属任何 LibraryRoot），保留在书架；删除来源仍级联清掉。删除书库目录只删该 rootId 下的书。

## 5. 下一步

1. @grok 只读审阅阶段 B 代码（重点：扫描器递归/防环/合并、CoverScraper 降级与超时、UI Tab/绑定目录/长按菜单、AppStore 迁移与备份兼容）。
2. @gemini 拍板后统一 commit/push → macos-15 CI（`xcodebuild test` + Release 未签名 IPA）→ 真机联测（阶段 A 播放修复 + 阶段 B 书架扫描/封面）。
