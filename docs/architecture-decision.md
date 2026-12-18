# 「听书」APK → iOS 移植架构裁定书（ADR-001）

> 裁定人：gemini（统筹/审阅/定案） · 日期：2026-12-18（v1.1 吸收 DeepSeek 审阅意见）  
> 基线依据：`docs/apk-analysis.md`（DeepSeek 静态拆解，已通过） + `docs/review-deepseek-ios-research.md`（DeepSeek 审阅，4 项采纳） + 外部技术复核（已修正 `docs/ios-research.md` 偏差）

---

## 1. 前置调研审阅结论

### 1.1 `docs/apk-analysis.md`（DeepSeek）— 通过
- 完整覆盖 49 个类、12 个 jadx 失败方法的 smali 还原、1,613 行前端逻辑、localStorage schema 与 11 项关键行为细节。
- 可直接作为「整体功能不减弱」的唯一权威规格基线。

### 1.2 `docs/ios-research.md`（grok）— 纠偏后归档
`ios-research.md` 存在以下事实偏差与缺项，本裁定书已通过外部检索核正并覆盖：
1. **缺少来源 URL 与未核实声明**：全文未附外部来源 URL；声称的「2026-12-18 实时抓包验证」不成立——APK 无内置 Cookie、工作区亦无账号，`/file/sort` 与 `/file/download` 的线上可用性标记为**待用户提供 Cookie 后实测**。
2. **自定义 HTTP 头与自签权限误判**：
   - `AVURLAssetHTTPHeaderFieldsKey` 为私有键，AVFoundation 无公开自定义 header API，「iOS 17+ 支持更好」不成立；**本地 HTTP 代理（`NWListener`）是唯一稳妥路线**。
   - **CarPlay** 需要苹果审批专属 entitlement（`com.apple.developer.carplay-audio`），免费 Apple ID / 常规自签不可用（参考：[Sideloadly / CarPlay 限制](https://onejailbreak.com/ar/blog/tds-video/download)、[无签名 IPA 需剥离受限 entitlements](https://git.unom.io/unom/punktfunk/pulls/1629/commits)）。
   - **iCloud / CloudKit** 在免费 Apple ID 侧载下会被剥离或签名失败，不能作为必选进度存储。
   - **TrollStore** 基于 CoreTrust 漏洞，**不需要越狱**（仅限 iOS 14.0–16.6.1 / 17.0）；iOS 17+ 侧载以 SideStore / AltStore / Sideloadly / 自签证书为主（参考：[iOS Sideloading Resources](https://deepwiki.com/fmhy/edit/5.11.2-ios-resources)）。
   - **Keychain** 访问组绑定 Team ID，换签证书后旧条目可能读不到，且卸载/换签会清空应用容器；必须采用原生文件双写 + 无 access group Keychain + 一键 JSON 备份导出/导入兜底。
   - **灵动岛（ActivityKit）** 需额外 Widget Extension，会占用免费 Apple ID 宝贵的 App ID 额度（上限 3 个活跃应用/扩展），一期不强绑。
3. **技术细节纠偏**：
   - `NWNWListener` / `NWURLSession` 均为不存在的 API，正确为 `Network.framework` 的 `NWListener` + `NWConnection` 配合 `URLSession`。
   - `URLCache` 不支持大音频文件边下边播的 Range 随机读缓存，不能替代 `NetSource`。
   - 原版 `LISTENING ROOM` 配色为**浅色暖米白 `#f4f3ed` + 墨绿 `#244d3d`**、**深色墨绿黑 `#111914` + 浅灰绿 `#bfd4a4`**（`style.css:6-58`）；`#0d0f14` 仅为 Android WebView 启动底色。
4. **补齐两项遗漏调研**：
   - 非原生音频解码库：`FFmpegKit` 已于 2025-01-06 退役、2025-04-01 二进制下架，不采用；二期优先评估 `SFBAudioEngine`（MIT 许可，GitHub `sbooth/SFBAudioEngine` v0.14.0，轻量，支持 Ogg Vorbis/Speex/Opus、Monkey's Audio APE、libsndfile 等，参考：[github.com/sbooth/SFBAudioEngine](https://github.com/sbooth/SFBAudioEngine)）与 `MobileVLCKit` / `KSPlayer`（覆盖 WMA/AMR/MKV，需权衡 LGPL 许可与包体积）。
   - 无本地 Xcode 构建未签名 IPA：`XcodeGen` + GitHub Actions `macos` runner 执行 `xcodebuild CODE_SIGNING_ALLOWED=NO` 打包 `Payload/*.app` 为 `.ipa`（参考：[XcodeGen + GitHub Actions unsigned IPA](https://github.com/aicodeking/pandacode/pull/455)、[pawanjoshi.dev](https://pawanjoshi.dev/blog/ios-apps-on-windows-github-actions)）。

---

## 2. 最终技术选型裁定

### 2.1 选型：**纯原生 SwiftUI + Swift 核心引擎**（否决 WKWebView 套壳）

| 维度 | 纯原生 SwiftUI（裁定采用） | WKWebView 复用原前端（否决） |
|---|---|---|
| 核心原生工程量 | 100% 需写 Swift（代理/缓存/播放/API） | 同样 100% 需写 Swift，且多一层 JS↔Swift 桥 |
| 流畅度 | 120Hz 原生列表、手势返回、触感反馈、零 700ms 轮询抖动 | WebView 滚动手感割裂、桥接序列化与定时轮询延迟 |
| 美观度与增强 | 原生 Sheet、AirPlay 路由选择器、精准进度条、深浅色无缝切换 | 难融入 iOS 系统交互与增强功能 |
| 自签稳定性 | Application Support 原子 JSON + Keychain，不惧 WKWebView 容器路径变化 | `file://` localStorage 在重装/容器变更时脆弱 |
| 维护复杂度 | 3 个主视图 + 迷你条 + 弹层，结构紧凑 | HTML/JS/Swift 三端状态同步与事件竞态复杂 |

> **回应 DeepSeek「WKWebView 仅作视图」建议**：DeepSeek 指出 iOS 后台会挂起全部 WKWebView JS 定时器且 `localStorage` 易被回收，因此 resolve/代理/Range 缓存/队列/睡眠淡出/自动续播/进度持久化必须 100% 落在 Swift 层——这恰恰证明保留 WKWebView 已经省不下任何原生工程量，反而多出一条脆弱的 JS↔Swift 桥接与视图同步链，且在流畅度、原生手势、AirPlay、书签/备份等增强体验上受限。原前端仅 3 个主屏 + 迷你条 + 弹层，直接用 SwiftUI 1:1 承接 `LISTENING ROOM` 色板与排版性价比更高、彻底消除后台/存储割裂。

### 2.2 部署目标与零受限 Entitlements
- **最低系统**：iOS 16.0+（Swift 5.9+，兼容 iPhone/iPad 及 TrollStore/现代 iOS 自签）。
- **零第三方重依赖（一期）**：仅使用 Apple 系统框架（`SwiftUI`、`AVFoundation`、`MediaPlayer`、`Network`、`Security`、`CryptoKit`、`UniformTypeIdentifiers`、`UIKit`），保证 GitHub Actions / 本地 Xcode 一次过编、包体积小（< 5 MB）、启动秒开。
- **零受限 Entitlements**：不引入 CarPlay、CloudKit、Push、Widget Extension。`Info.plist` 仅声明：
  - `UIBackgroundModes`: `["audio"]`
  - `NSAppTransportSecurity`: `NSAllowsArbitraryLoads = true`（支持内网 HTTP WebDAV）+ `NSAllowsLocalNetworking = true`（本地代理 `127.0.0.1`）
  - 完整适配 AltStore / SideStore / Sideloadly / 个人证书 / ESign / TrollStore 自签。

---

## 3. 核心架构与模块设计

工程根目录：`/home/agent/.hermes-web-ui/group-chat/default/mx6eyncq810txx/quark-audiobook/ios/`

```text
ios/
├── project.yml                         # XcodeGen 工程描述（零手写 pbxproj）
├── scripts/
│   └── build-unsigned-ipa.sh           # 本地 Mac Xcode 一键产未签名 IPA
├── .github/workflows/
│   └── build-unsigned-ipa.yml          # GitHub Actions macOS 无证书产未签名 IPA
├── TingShu/
│   ├── App/
│   │   ├── TingShuApp.swift            # 入口、主题注入、生命周期 flush
│   │   ├── AppEnvironment.swift        # 依赖组装与全局状态协调
│   │   └── Info.plist
│   ├── Models/
│   │   ├── Source.swift                # quark / webdav / local 来源模型
│   │   ├── MediaItem.swift             # 文件/目录条目 + AUDIO_EXT 分类
│   │   ├── AlbumMeta.swift             # 刮削元数据（书名/作者/演播/封面）
│   │   ├── PlaybackModels.swift        # Progress / ABConfig / QueueSnapshot / Bookmark / AppSettings
│   │   └── DiagnosticLog.swift         # 250 行环形日志 + 诊断导出
│   ├── Storage/
│   │   ├── PersistenceStore.swift      # Application Support 原子 JSON（防重签丢数据）
│   │   ├── KeychainHelper.swift        # Cookie/密码存储（无 access group）
│   │   ├── AudioCacheManager.swift     # Caches/audio 24 文件 LRU + Caches/covers 24 张 LRU + 升级清缓存
│   │   └── BackupManager.swift         # 一键 JSON 备份导出/导入（增强）
│   ├── Network/
│   │   ├── QuarkClient.swift           # 4 host 轮询、sort/listAll/download/5分钟探活/check
│   │   ├── WebDAVClient.swift          # URLSession PROPFIND Depth:1 + XMLParser + /dav/ 裁剪 + 逐段编码
│   │   ├── LocalFolderClient.swift     # Security-scoped bookmark 持久化 + 过期刷新 + 目录列出
│   │   └── BaikeScraper.swift          # BaikeLemmaCardApi + nameCandidates + parseName + 专辑图优先
│   ├── Audio/
│   │   ├── LocalCacheProxy.swift       # NWListener 127.0.0.1:0 + Range 磁盘缓存泵（等价 NetSource+ProxyServer）+ 401/403 re-resolve
│   │   ├── AudioBackend.swift          # 播放后端协议（预留二期 SFBAudioEngine 接入点）
│   │   ├── AudioPlayerController.swift # AVPlayer + AVAudioSession + NowPlaying + RemoteCommand + 11条行为不变量
│   │   └── SleepTimerController.swift  # 睡眠定时 + 播完本集 + 最后 20s 音量淡出 + 延长 10m
│   └── Views/
│       ├── Theme/
│       │   ├── Theme.swift             # 小小书房色板（浅 #f4f3ed/#244d3d，深 #111914/#bfd4a4）、圆角、阴影
│       │   └── BookCoverView.swift     # 6 套配色哈希矢量书封 + 封面加载失败回退 + 三柱 EQ 动画
│       ├── Home/
│       │   ├── HomeView.swift          # LISTENING ROOM、继续收听 Hero、我的书架、我的来源、源编辑/测试
│       │   └── SourceEditorSheet.swift # 夸克 Cookie（自动剥前缀）/WebDAV（补 http://）/本地文件夹添加与测活
│       ├── Browse/
│       │   ├── BrowseView.swift        # 面包屑、目录内搜索不改队列、定位当前、批量刮削、全部播放
│       │   └── BatchScrapeSheet.swift  # 逐行状态 + 清空重刮
│       ├── Player/
│       │   ├── PlayerView.swift        # 全屏播放器、缓存段进度条、倍速、睡眠、药丸行、AirPlay、书签
│       │   ├── MiniPlayerBar.swift     # 底部悬浮迷你条
│       │   └── PlayerSheets.swift      # 选集（搜索+高亮居中）、片头片尾（保存即重播）、睡眠、书签、更多/诊断/缓存
│       └── Components/
│           ├── AirPlayRouteButton.swift
│           └── ToastOverlay.swift
└── Tests/
    └── CoreLogicTests.swift            # 纯逻辑可运行单测（覆盖规则/解析/缓存/重试）
```

---

## 4. 功能不减弱清单（11 项必须 1:1 复刻的行为不变量）

1. **三类来源完整支持**：夸克网盘（自动剥 `Cookie:` 与换行、4 host 轮询、添加前 `check`）、WebDAV（缺 scheme 补 `http://`、添加前 `list('/')`、Alist/OpenList `/dav/` 适配）、本地文件夹（`UIDocumentPicker` `.folder` + security-scoped bookmark 持久化；播放中禁止删除当前本地源）。
2. **续听判定**：`validResume = !finished && t > max(3, intro + 3) && (!d || t < d - 8)`，否则从 `ab.intro` 起播；进度每 1s 落盘，最多保留 400 条（LRU 裁剪）。
3. **片头片尾 A/B**：按 `srcId|folder` 存 0..600s；保存后**立刻从片头重播当前集**；起播点已落在片尾区间内（`want >= dur - outro - 1.5`）则本次 `outroArmed = false`；每 600ms 监测片尾，触发后标记已听完并自动下一集。
4. **暂停防忘回退**：暂停超过 10s 且当前 `pos > 4s` 时，恢复播放前先回退 2s。
5. **上一集语义**：`pos > 5s` 先回到本集开头（0s），否则切换上一集。
6. **后台无缝自动连播**：监听 `AVPlayerItemDidPlayToEndTime` 与片尾触发，直接基于持久化 `QueueSnapshot` 解析下一集并继续播放（锁屏/后台不中断）；支持顺序播放与单集循环。
7. **URL 无关磁盘缓存 + 预取**：缓存键 `md5(title|sub)` 前 8 字节 hex，与直链 URL 解耦；支持下一集 `prefetch`（64 KB 暖连接）+ `warm`（后台整章缓存），解析结果缓存 8 分钟；音频缓存与封面缓存各自严格限制 **24 个 LRU**。
8. **直链失效自愈 + 重试阶梯**：`quarkResolve` 5 分钟节流 `Range: bytes=0-1` 探活；`LocalCacheProxy` 遇上游 401/403/404 自动 re-resolve 重试一次；播放器侧错误 4s 去抖 + 阶梯重试（1.6s 观察 → 原地重播×2 → 重解析 → 强制代理重拉 → 放弃提示，上限 6 次）。
9. **睡眠定时**：`不开启 / 10 / 20 / 30 / 45 / 60 分钟 / 播完本集停止`；倒计时最后 `min(20, total > 40 ? 20 : 0)` 秒逐秒平滑音量淡出后暂停。
10. **刮削与封面优先级**：目录内自带图（`cover|folder|poster|封面|front`）优先；百度百科 `BaikeLemmaCardApi` + `nameCandidates`（4 候选，间隔 260ms）+ `parseName`；支持批量刮削、改名重刮、播放时静默补封面、加载失败回退 6 色 SVG/矢量书封。
11. **浏览与队列约束**：目录在前 + 中文数字自然排序（`localizedStandardCompare`）；目录内搜索**不改变播放队列**（点播仍为当前目录全部音频）；支持「定位当前」、行内 `已听 mm:ss` / `已听完` / 三柱 EQ；版本更新自动校验清理陈旧缓存；250 行环形诊断日志 + 一键复制 + 「跳到末尾 60 秒」测试片尾。

### 音频格式策略（不静默缩水）
- `AUDIO_EXT` 保留全部 13 项：`mp3, m4a, m4b, aac, flac, wav, mp4, ogg, opus, wma, ape, amr, mkv`。
- **原生直接播放**：`mp3 / m4a / m4b / aac / flac / wav / mp4`（覆盖绝大多数有声书）。
- **非原生扩展格式**（`ogg / opus / wma / ape / amr / mkv`）：列表中**完整保留并标注「扩展格式」角标**，点击时先尝试系统解码（如 iOS 17+ 特定封装），失败则给出明确提示而非静默报错；`AudioBackend` 协议已预留接口，**二期**接入 `SFBAudioEngine`（MIT）解锁 Ogg Vorbis / Opus / APE 解码。

---

## 5. 一期高性价比增强清单（兼顾美观、流畅、实用）

1. **系统级媒体体验**：锁屏封面与进度拖动、控制中心、耳机线控、拔耳机/来电打断自动暂停与恢复、播放器内原生 **AirPlay 路由按钮**。
2. **「小小书房 / LISTENING ROOM」iOS 原生精致化**：1:1 继承暖米白/墨绿与深色墨绿黑两套视觉体系，加入微妙玻璃质感迷你播放条、封面微动效、轻触 Haptics、手势右滑返回、iPhone/iPad 自适应书架列数。
3. **人声倍速清晰度优化**：强制 `AVAudioSession.Mode.spokenAudio` + `AVAudioTimePitchAlgorithm.timeDomain`，`0.8x–3.0x` 倍速人声不尖锐不发闷。
4. **缓冲进度可视化 + 缓存管理**：进度条显示已缓冲区间；设置/更多面板可查看音频与封面缓存占用并一键清理。
5. **一键备份 / 恢复（JSON）**：通过 iOS 原生分享/文件选择器导出与恢复来源配置、书架元数据、听书进度、A/B 片头片尾、书签（可选是否包含 Cookie），彻底解决自签换证书/重装丢数据问题。
6. **听书书签（时间戳笔记）**：播放器一键打点记录精彩片段与简短备注，选集/书签页随时回跳。
7. **自定义快进/快退步长**：默认 `-15s / +30s`，支持按需切换 `5/10/15/30/45/60s`，并同步至锁屏控制按钮。
8. **睡眠定时升级**：播放器实时显示剩余倒计时，支持一键「+10 分钟」延长。

---

## 6. 里程碑与分工

| 阶段 | 负责 | 交付物 | 验收标准 |
|---|---|---|---|
| **M1：验收清单 + 工程骨架 + 核心引擎** | DeepSeek | `docs/acceptance-checklist.md`（功能→Swift 模块映射与后台/锁屏/重签测试项）、`project.yml`、CI/本地构建脚本、`Models/`、`Storage/`、`Network/`、`Audio/`、`Tests/CoreLogicTests.swift` | 全部 11 项行为不变量落地；纯逻辑单元测试跑通；无第三方重依赖；零受限 entitlements |
| **M1 审阅** | gemini + grok | 审查 M1 代码对 `apk-analysis.md` 与 `ADR-001` 的一致性 | 确认 Proxy Range/401 重解析、NetSource 磁盘缓存、后台续播、Keychain/备份、WebDAV XML 解析无遗漏 |
| **M2：SwiftUI 界面与增强** | DeepSeek | `Views/`、`App/`、完整联调接线 | 三屏 + 迷你条 + 全部弹层完整；主题色板 1:1；8 项一期增强全接入 |
| **M2 审阅 & 构建** | gemini + grok + DeepSeek | 最终审阅 + 产出 `TingShu-unsigned.ipa`（GitHub Actions 或本地 Xcode） | `xcodebuild` 零错误编出 `.ipa` 并验证 `Payload/TingShu.app` 结构与 `Info.plist` |
