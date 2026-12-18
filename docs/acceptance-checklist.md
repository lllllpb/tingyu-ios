# M1 验收清单：APK 功能 → Swift 模块映射 + 自签回归测试项

> 交付：DeepSeek（M1 执行） · 日期：2026-12-18
> 基线：[`docs/apk-analysis.md`](apk-analysis.md)（11 项行为不变量） · 裁定：[`docs/architecture-decision.md`](architecture-decision.md)（ADR-001）
> 工程根：`ios/`（42 个 Swift 文件 8,844 行 + 1 测试文件 636 行；零第三方依赖；零受限 entitlements；M2.3 起含 `Assets.xcassets` AppIcon）

---

## 1. 原生层 → Swift 模块映射（Android 49 类 → iOS）

| Android（APK） | iOS 模块 | 覆盖内容 | 状态 |
|---|---|---|---|
| `Api`（夸克部分 103-348） | `Network/QuarkClient.swift` + `QuarkParsing.swift` + `HTTPCommon.swift` | 4 host 轮询（`drive-pc → drive-m → drive → drive-h`）、`/file/sort` 全参、`listAll`（200×≤100 页）、`/file/download`、`Range: bytes=0-1` 5 分钟节流探活、`require_login`/401 → `Cookie 已失效`、`check` | ✅ M1 |
| `Api`（WebDAV 431-485, 524-674, 738-760） | `Network/WebDAVClient.swift` + `WebDAVParsing.swift` | `PROPFIND Depth:1` + Basic、`URLSession` 替代自写裸 socket、`/dav/` 前缀裁剪（Alist/OpenList）、逐段 URL 编码（`+`→`%2B`、空格→`%20`）、401/404 文案 | ✅ M1（XML 解析已单测） |
| `Api`（本地 SAF 350-429） | `Network/LocalFolderClient.swift` | security-scoped bookmark 持久化、stale 刷新、目录过滤（隐藏项 / 目录 / `AUDIO_EXT`）、越界路径保护 | ✅ M1（需真机验证授权持久化） |
| `Api.scrape`（143-192） | `Network/BaikeScraper.swift` + `MediaResolver.scrapeAlbum` | `BaikeLemmaCardApi`（scope=103/appid=379020）、160 字截断、`card[]` 作者提取、候选名依次尝试（间隔 260ms） | ✅ M1 |
| `NetSource`（396 行） | `Audio/AudioCacheSession.swift` | 磁盘缓存 `audio/<md5(title\|sub)[:16]>.dat` + `.size`（URL 无关）、`Range` 顺序泵（失败重试 5 次 × 300ms）、206 总长解析、200 忽略 Range 时清零重下、按 offset 阻塞读 / 顺序读 | ✅ M1（需真机联调） |
| `ProxyServer`（199 行） | `Audio/LocalCacheProxy.swift` | `NWListener` 绑 `127.0.0.1:0`、`/s/<tok>` 表上限 500 FIFO、注入 Cookie/Referer/Authorization、透传 Range/206、上游 401/403/404 → 用 `ResolveRef` 重解析后重试一次、HEAD/416 处理、无总长退化直连 | ✅ M1（需真机联调） |
| `PlayerService`（1,657 行） | `Audio/AudioPlayerController.swift` + `AudioBackend.swift` + `SleepTimerController.swift` + `Audio/PlaybackPolicy.swift` | 播放/暂停/恢复/seek/倍速/上一集/下一集/睡眠；`onPrepared` 规则；1s 进度落盘；片尾 600ms 监测 + `outroArmed=false` 保护；`ended` 自动续播；暂停 >10s 回退 2s；上一集 >5s 回 0；`loop=one`；睡眠最后 20s 淡出 + `-1` 播完本集；打断/拔耳机；`MPNowPlayingInfoCenter` + `MPRemoteCommandCenter`；4s 错误去抖；250 行环形日志 | ✅ M1（行为规则已单测） |
| `Bridge`（16 个 `@JavascriptInterface`） | 由 SwiftUI 直接调用 `AppStore` / `AudioPlayerController` / `MediaResolver` / `LocalCacheProxy` | `api/list/listAll/resolve/probe/check/scrape`、`play/ctl/prefetch/warm`、`savedPos/saveQueue/queue`、`theme`、`setCover`、`state/diag/info`；`toast/screenOn/meta` 按分析结论**裁掉** | ✅ M1（`theme/setCover` 归 M2 视图） |
| `MainActivity`（189 行） | `App/TingShuApp.swift` + `App/AppEnvironment.swift` + `Storage/AudioCacheManager.swift` | 入口、依赖装配、升级版本变化清缓存（`CFBundleShortVersionString+CFBundleVersion`）、返回键分层归 M2 `NavigationStack` | ✅ M1 最小宿主（M2 换完整界面） |
| `SharedPreferences`（ts_*） | `Storage/PersistenceStore.swift` + `AppStore.swift` + `KeychainHelper.swift` | 8 份原子 JSON（Application Support）：sources/pos/recent/settings/ab/meta/queue/bookmarks；进度 400 条 LRU；recent 20 条去重；Cookie 双写 Keychain（无 access group）+ JSON；`p_<cacheKey>` UserDefaults 镜像 | ✅ M1（业务规则已单测） |
| 升级清缓存 | `Storage/AudioCacheManager.swift` | 24 音频 / 24 封面 LRU；版本变更 `clearAll()` | ✅ M1 |
| 备份增强（ADR §5.5） | `Storage/BackupManager.swift` | 一键 JSON 导出/导入（merge / replace），`includeSecrets` 可选是否含 Cookie/密码 | ✅ M1（编解码与脱敏已单测） |

### 前端 1,613 行 `app.js` 功能映射（全部归 M2 视图，但底层能力已在 M1 就位）

| app.js 区块 | M1 已提供的能力 | M2 承接 |
|---|---|---|
| 来源管理（1353-1434） | `Source.normalizeCookie/normalizeWebDAVBase`、`MediaResolver.check`、`AppStore.add/update/removeSource` | `SourceEditorSheet` |
| 首页（247-297） | `AppStore` 的 sources/meta/recent、`QueueSnapshot` | `HomeView` |
| 浏览（616-729） | `MediaSorter.browseList/browseSort/search/pickFolderCover`、`MediaResolver.listAll` | `BrowseView` |
| 队列与播放（731-885） | `startQueue/playIndex`（`PlaybackPolicy.startPosition`）、`preloadNext`（`prefetch`+`warm`）、`RetryPolicy` | `PlayerView` |
| 播放器 UI（1064-1144） | `PlayerState`、`skipForward/skipBackward`、`cycleSpeed`、`toggleLoop`、`setSpeed` | `PlayerView` / `MiniPlayerBar` |
| 选集 / AB / 睡眠 / 更多（1225-1339） | `abConfig/setAB`、`applySleepTimer/extendSleep`、`jumpToNearEnd` | `PlayerSheets` |
| 刮削（301-360, 431-554） | `ScrapeNaming.parseName/nameCandidates`、`MediaResolver.scrapeAlbum`、`AppStore.setAlbumMeta/clearAlbumMeta/setFolderCover` | `BatchScrapeSheet` |
| 主题（232-244） | 色板常量待 M2 落 `Theme.swift`（`#f4f3ed/#244d3d`、`#111914/#bfd4a4`） | `Theme` |
| 诊断（1248-1283） | `DiagnosticLog.dump()`、`PlayerState` | 更多面板「诊断日志」 |

---

## 2. 11 项行为不变量 → 落点与验证

| # | 不变量 | 代码落点 | 单测 |
|---|---|---|---|
| 1 | 三类来源 + 添加前测活 + 播放中禁删本地源 | `MediaResolver` / `AppStore.removeSource`（M2 加「播放中禁删」守卫） | `testSourceNormalization` |
| 2 | 续听判定 `!finished && t > max(3,intro+3) && (!d \|\| t < d-8)`；1s 落盘；400 条裁剪 | `PlaybackPolicy.validResume/startPosition/pruneProgress`、`AppStore.setProgress` | `testValidResumeRules` `testStartPositionOrder` `testPruneProgressKeeps400Newest` |
| 3 | 片头片尾 0..600、保存即重播、`outroArmed=false` 保护、600ms 监测 | `AppStore.setAB`（clamp）、`PlaybackPolicy.outroArmed/outroReached`、`AudioPlayerController.handleOutro` | `testOutroArmedGuardAndTrigger` `testABConfigClampAndLookup` |
| 4 | 暂停 >10s 且 pos>4s 恢复先回退 2s | `PlaybackPolicy.resumePosition`、`AudioPlayerController.resume` | `testResumeRewindAndPreviousSemantics` |
| 5 | 上一集 pos>5s 先回本集开头 | `PlaybackPolicy.prevPosition`、`AudioPlayerController.previous` | 同上 |
| 6 | 后台自动连播（`AVPlayerItemDidPlayToEndTime`）+ `loop=one` | `AudioPlayerController.handleEnded/next`、`AVPlayerBackend` 监听 | 逻辑经 `PlaybackPolicy`/队列单测；真机后台待验 |
| 7 | 缓存键 `md5(title\|sub)[:8 字节]`；prefetch 64KB + warm 整章；24 LRU | `MD5`、`AudioCacheManager.cacheKey`、`AudioCacheManager.pruneAudio/pruneCovers`、`LocalCacheProxy.prefetch/warm` | `testMD5KnownVectors` `testCacheKeyIsFirstEightBytesOfMD5TitlePipeSub` |
| 8 | 直链 5 分钟探活 + 401/403 re-resolve 重试一次 + 重试阶梯（1.6s→重播×2→重解析→代理→放弃，上限 6） | `QuarkClient.resolve/probeIfNeeded`、`AudioCacheSession.reresolveAndRestart`、`LocalCacheProxy.directFetch`、`RetryPolicy` | `testRetryLadderSequence` `testRetryLadderLocalSourceSkipsProxy` |
| 9 | 睡眠 10/20/30/45/60/播完本集；最后 20s 淡出（>40s 才淡） | `SleepTimerController`、`PlaybackPolicy.sleepFadeSeconds/fadeVolume` | `testSleepFadeRules` |
| 10 | 刮削 `nameCandidates` 4 候选 + `parseName` + 目录图优先 | `ScrapeNaming`、`AppStore.setFolderCover`、`MediaResolver.scrapeAlbum` | `testParseNameBasics` `testNameCandidatesOrder` `testPickFolderCoverPrefersNamedCover` `testFolderCoverPriorityAndMetaCleanup` |
| 11 | 目录在前中文自然排序、搜索不改队列、诊断日志 250 行、扩展格式保留不剔除 | `MediaSorter`、`AudioExt`（13 项）、`DiagnosticLog` | `testBrowseSortDirsFirstAndNaturalOrder` `testSearchDoesNotAffectQueue` `testExtendedFormatsKeptAndFlagged` `testDiagnosticLogRingLimit` |

---

## 3. 真机回归测试项（M2 联调 / 交付前必跑，模拟器不可替代）

### A. 后台与锁屏
1. 播放中锁屏 → 锁屏显示标题/专辑/进度；控制中心播放/暂停/上一集/下一集/拖动进度全部生效（`MPRemoteCommandCenter`）。
2. 播放中切到主屏 / 其它 App / 熄屏 10 分钟 → 持续出声；`AVPlayerItemDidPlayToEndTime` 触发后**锁屏下**自动切下一集（不等 App 回前台）。
3. 暂停 >10s 后从锁屏恢复 → 回退 2s；锁屏「上一集」在 pos>5s 时只回本集开头。
4. 拔耳机 / 断蓝牙 → 自动暂停；来电/系统提示音打断结束后自动恢复（`AVAudioSession.interruptionNotification` + `.shouldResume`）。
5. 睡眠定时 10 分钟 → 最后 20s 淡出至静音 → 暂停并保持后台音频会话不报错；扩展「+10 分钟」有效。
6. 飞行模式 + 已缓存整章（`warm`）→ 离线可播放（缓存命中不依赖直链）。

### B. 直链失效与重试
7. 播放中让直链失效（等过期或删 Cookie）→ 日志出现 `上游返回 403` → `reresolveAndRestart` 成功续播，不中断听感。
8. Cookie 失效 → `Cookie 已失效，请重新复制` 明确提示；重试阶梯停在 give-up 并 toast。
9. 弱网（Network Link Conditioner 100% Loss / Very Bad）→ 不卡死线程；`waitForData` 30s 超时后退化直连或报错。

### C. 格式策略
10. `mp3 / m4a / m4b / aac / flac / wav / mp4` 正常播放与 seek。
11. `ogg / opus / wma / ape / amr / mkv` 仍在列表且带「扩展格式」提示，点击给明确文案（不静默报错/不消失）。

### D. 来源
12. 夸克 Cookie 粘贴带 `Cookie:` 前缀与换行 → 自动剥离后可测活；改 Cookie 不丢进度/片头片尾。
13. WebDAV（Alist/OpenList，`/dav/` 挂载 + 中文/空格/`+` 路径）能列目录并播放；401 报「用户名或密码错误」。
14. 本地文件夹：选择授权 → 杀进程重开仍可列目录（bookmark 持久化）；移动文件夹后自动刷新 bookmark 或提示重新授权。

### E. 自签 / 重签（ADR 明确要求）
15. 用 AltStore / SideStore / Sideloadly / 个人证书 / ESign / TrollStore 任一路径安装未签名 IPA 成功，图标名「听书」。
16. **换签（不同证书/Team ID）后**：进度与来源仍在（Application Support JSON 未被清空场景）；若容器被清空 → 用「导出备份 → 换签 → 导入备份」恢复全部进度、来源、AB、书签（含/不含 Cookie 两档）。
17. `UIBackgroundModes: audio` 生效（锁屏播放不断）；不需要任何受限 entitlement（无 CarPlay / CloudKit / Push / Widget）。
18. 无网络权限被 ATS 拦截：`http://192.168.x.x` WebDAV 可连（已声明 `NSLocalNetworkUsageDescription`）；`127.0.0.1` 代理可连。

### F. 升级清缓存
19. 改 `MARKETING_VERSION` 或 `CURRENT_PROJECT_VERSION` 覆盖安装 → 磁盘缓存清空；同版本重装不清空。

---

## 4. M1 已完成的自验（有真实输出）

| 检查 | 方式 | 结果 |
|---|---|---|
| 纯逻辑核心编译 | Linux Swift 6.0.3（`swift build`，14 个 Foundation-only 源文件） | ✅ `Build complete` |
| 纯逻辑单测 | 同上 `swift test`（39 个用例，覆盖 MD5/缓存键/续听/片尾/回退/重试阶梯/命名/排序/队列起播定位/夸克 JSON/WebDAV XML+编码/Range/持久化/队列合并/日志环） | ✅ `Executed 39 tests, with 0 failures` |
| 网络层类型检查 | 同上，加入 `QuarkClient` / `WebDAVClient` / `BaikeScraper` / `AudioCacheSession` | ✅ `Build complete` |
| `Info.plist` | `plistlib` 解析 | ✅ 17 键（M2.3 增 `NSLocalNetworkUsageDescription`）；`UIBackgroundModes=['audio']`；ATS `NSAllowsArbitraryLoads/NSAllowsLocalNetworking = true` |
| AppIcon 资源 | Pillow 实测 `AppIcon.png` + `Contents.json` 解析 | ✅ `1024x1024` RGB（无 alpha），`ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` |
| 全量语法 | `swiftc -parse` 43 个 Swift 文件 | ✅ `parse_rc=0` |
| iOS SDK 编译 / 模拟器测试 / 未签名 IPA | 需要 macOS + Xcode（本沙箱仅 Linux） | ⏳ 待 gemini/grok 在 CI 或本机 `bash ios/scripts/build-unsigned-ipa.sh` 验证 |

> **未验证项（诚实声明）**：`AVFoundation` / `MediaPlayer` / `Network` / `Security` / SwiftUI 相关文件只能在 Xcode 里编译；`LocalFolderClient` 的 bookmark API 也是 iOS-only。逻辑已单独抽成 Foundation-only 文件并用真实编译器跑过单测，但**完整工程第一次 `xcodegen generate && xcodebuild` 仍可能有少量签名/API 细节需要修**。

---

## 5. 二期边界（M2 / M2.3 已落地）

- `Views/` 全部（Theme/Home/Browse/Player/Components）、三屏导航、播放中禁删本地源、封面下载/降采样、改名重刮输入框、播放自动补封面（`ensureCover`）、AppIcon 与局域网权限说明均已落地（见 `m1.1-m2-delivery.md` §2/§7）。
- 剩余待验证：iOS SDK 首次 `xcodegen generate && xcodebuild`、模拟器单测与真机回归（§3）。
- 扩展格式二期：`SFBAudioEngine` 实现 `AudioBackend` 后在 `AudioBackendFactory.make(ext:)` 切换（接口已留）。

---

## 6. 阶段 B（书库重构）映射与新增验收

> 详见 [`docs/phase-b-delivery.md`](phase-b-delivery.md) · Linux 验证：`swift test` 52/0、`swiftc -parse` 51 文件 0 error、AppStore/BackupManager/LibraryService 类型检查 0 error

### 6.1 新增模块映射

| 能力 | 模块 | 单测 / 验证 |
|---|---|---|
| LibraryRoot / Book 模型 + meta 迁移 | `Models/LibraryModels.swift` | `testLibraryMigrationFromMetaSkipsFailedAndMapsCoverSource`、`testLibraryPersistenceRoundTrip`、`LibraryAppStoreTests.testFirstReloadMigratesMetaToBooksAndWritesFile` |
| 书库持久化 + 级联 + 备份 | `Storage/AppStore.swift`、`PersistenceStore.swift`、`BackupManager.swift` | `LibraryAppStoreTests`（级联/去重/备份兼容旧格式） |
| 递归叶子目录扫描 + 增量合并 | `Network/LibraryScanner.swift` | `testLibraryScannerFindsNestedLeafBooksAndIgnoresJunk`、`testLibraryScannerMaxDepthCycleAndCancellation`、`testLibraryScannerMergePreservesScrapedAndLocked` |
| 书名清洗 | `Models/AlbumMeta.swift`（`ScrapeNaming.cleanBookTitle`） | `testCleanBookTitleStripsNoiseTags`（旧 `parseName`/`nameCandidates` 用例不变） |
| 四级封面链 + 目录封面本地缓存 | `Network/CoverScraper.swift` | `testCoverScraperFourLevelFallbackOrder`、`testCoverScraperParsesSogouAndBingImages` |
| 扫描 / 自动刮削编排 | `App/LibraryService.swift` | 类型检查通过；真机验证进度/取消/重刮 |
| 双 Tab 主框架 + 书架首页 | `App/TingShuApp.swift`、`Views/Home/HomeView.swift` | 语法解析通过；待 CI / 真机 |
| 书库管理页 + 来源管理 + 备份/诊断入口 | `Views/Library/LibraryManageView.swift` | 语法解析通过；待 CI / 真机 |
| 设为书库目录 | `Views/Browse/BrowseView.swift` | 语法解析通过；待 CI / 真机 |
| 封面缓存 200 | `Storage/AudioCacheManager.swift` | `maxCoverFiles == 200` |

### 6.2 新增真机验收项（阶段 B）

20. 底部双 Tab「书架 / 书库」，「书架」为默认首屏；迷你播放条在根页不遮挡 TabBar，进入浏览/播放页后仍悬浮。
21. 添加来源 → 进入 `/音书/有声/我的26岁女房客` → 点「设为书库目录」→ 返回书架出现 1 本《我的26岁女房客》（封面用目录内 `cover.jpg`，集数=目录内音频数，不重复拆书）。
22. 「刷新书库」重扫：已刮削书名/封面保留；手动「改名重刮」后 `coverLocked` 生效（再次刷新不被覆盖）；目录文件增减后集数更新、已消失目录从书架移除。
23. 刮削失败/离线：书架仍显示清洗后书名 + 矢量书封；联网后长按「重新刮削」可补封面（baike → sogou → bing 顺序）。
24. 长按书籍：改名重刮 / 重新刮削 / 查看目录 / 移出书架 均生效；移出书架不改动网盘文件；点书直接进章节列表并可播放。
25. 「书库」页：单目录扫描 / 扫描全部 / 进度条 / 取消 / 删除书库目录确认；来源增改删与测活仍正常；备份导出包含书库与书架，导入旧版备份（无书库字段）不报错。
26. 删除来源级联清掉其书库目录、书架条目与刮削记录；删除书库目录仅移除该书库下的书架条目。

### 6.3 阶段 A 复审/收口补丁映射（2026-12-18）

| 修复 | 位置 | 单测 / 验证 |
|---|---|---|
| 同代错误去抖 + 解析失败统一走 `handleFailure`（不再被上一代 4s 去抖吞掉，重试阶梯可推进） | `Audio/AudioPlayerController.swift`、`Audio/RetryPolicy.swift` | `testErrorDebounceIsPerGeneration`（跨 generation 不去抖 / 同代 4s 内去抖） |
| `streamFallback` 已发响应头后不再重复写 502；异常断连直接 `cancel()` | `Audio/LocalCacheProxy.swift` | `testProxyWireRangePassthroughAndCloseHeader` + 语法解析；真机待验 |
| `AudioCacheSession` 注释同步「首 64 字节」；`CoverScraper` 专用无 Cookie 重定向会话；`LibraryAppStoreTests.makeStore` 补 `@MainActor`；`HomeView.continueInfo` 与 `AudioPlayerController.updateNowPlaying` 优先读 `Book`（`displayTitle`/`coverURL`，file:// 直读兜底）再回退 `AlbumMeta` | `Audio/AudioCacheSession.swift`、`Network/CoverScraper.swift`、`Tests/LibraryAppStoreTests.swift`、`Views/Home/HomeView.swift`、`Audio/AudioPlayerController.swift` | `swift test` 52/0、`swiftc -parse` 51 文件 0 error；iOS 真机待验 |
