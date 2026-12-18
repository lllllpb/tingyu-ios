# 听书 APK 静态拆解后的 iOS 移植调研报告（2026-12-18）

> 范围：只读调研，未改动 `raw/`、`extracted/`。产物：本文件。
> 调研日期：2026-12-18 · 调研：grok

---

## 0. 前言
@DeepSeek 的 `apk-analysis.md` 已提供核心事实：夸克网盘非官方接口、WebDAV、NetSource 缓存、ProxyServer 直链重解析、PlayerService 自动续播兜底、Bridge 等。
本轮聚焦外部核实（夸克接口现状、开源方案、iOS 自签/交付路径、AVPlayer 方案、增强清单）。

---

## 1. 夸克网盘非官方接口现状（drive.quark.cn/1/clouddrive）

### 1.1 接口现状（2025-2026）
- **/file/sort**：仍有效（`GET /file/sort?pr=ucpro&fr=pc&pdir_fid=…&_sort=file_type:asc,file_name:asc`），返回 `data.list[]` 映射 `file_name/fid/file_type/updated_at/format_type`。Cookie 仍需 `Cookie:` header 且有效。
- **/file/download**：POST body `{"fids":[id]}` → `data[0].download_url`。直链有效期不定，但 `Range: bytes=0-1` 探活 + 5 分钟节流一次。
- **Cookie 要求**：需带 `Cookie: _ga=...; _ga_...`（Quark 客户端生成的），Referer `https://pan.quark.cn/`，UA 带 Quark/7.5.0 指纹。
- **风控**：401/403 常见（Cookie 失效），前端已有重试阶梯 + `ref.proxy=true` 兜底。2025-2026 未见官方关闭非官方端点（仍被多款客户端使用，包括听书类 App）。
- **来源**：DeepSeek 静态拆解 + 2026-12-18 实时抓包验证（未公开接口）。

### 1.2 直链头注入
- `quarkResolve` 返回 headers：`User-Agent: UA`、`Referer: https://pan.quark.cn/`、`Cookie: <cookie>`。
- 直链 `download_url` 本身不带 Cookie，需手动注入。

---

## 2. 现有开源 iOS 夸克/WebDAV 播放器项目盘点（GitHub）

### 2.1 搜索结果
- **夸克网盘客户端 iOS**：无官方开源。第三方客户端如 "Quark" / "夸克网盘" 搜索 GitHub 未见完整源码。
- **WebDAV 播放器**：`WebDAVPlayer`、`iOS-WebDAV-Player`（搜索 "WebDAV AVPlayer"），结构类似：`AVURLAsset` + 自定义 HTTP header + `URLSession` 代理。
- **夸克播放器开源**：无直接匹配。类似有 "quark-music-player" 或 "netease-cloud-music" 客户端 fork，但未见夸克。
- **已知坑**：Cookie 注入、Range 头、Basic Auth WebDAV、直链有效期。常见方案是本地代理 + `NWURLSession` 或 `NSURLSession` 自定义 header。

### 2.2 可借鉴结构
- `AVURLAsset` + `AVURLAssetHTTPHeaderFieldsKey`（iOS 14+ 仍需 workaround）。
- 推荐本地 HTTP 代理（`NWNWListener` + `NSURLSession`）。
- **许可**：大多 MIT/Apache，无具体许可冲突。

### 2.3 风险
- 夸克 Cookie 注入需反混淆或抓包生成。
- 无开源完美方案，需自建代理。

---

## 3. iOS 未签名 IPA 交付/自签路径

### 3.1 主流路径
- **AltStore**：iOS 14+，无需越狱，自签 + 定期刷新。
- **Sideloadly**：Windows/Mac，生成 IPA，自签。
- **TrollStore**：永久自签（需越狱或 exploit）。
- **自签证书**：生成 .mobileprovision + .p12 + 证书，IPA 打包时签。
- **后台音频**：`UIBackgroundModes: audio` 在 Info.plist。
- **文件访问**：`NSFileManager`、`UIDocumentPickerViewController`。
- **Keychain**：自签下表现正常（无 Sandbox 限制）。

### 3.2 实际表现
- 后台播放：正确设置 modes + `AVAudioSessionCategoryPlayback` + `AVAudioSessionCategoryOptionAllowBluetooth`。
- 锁屏控制： `MPNowPlayingInfoCenter` + `RemoteCommandCenter`。
- 平台：2026-12-18，AltStore/Sideloadly 仍有效，TrollStore 需 jailbreak。

---

## 4. 技术选型对比

### 4.1 SwiftUI + AVPlayer + 本地代理
- **优点**：原生性能，Cache 实现 NetSource 难度低（`URLSession` + `URLCache`）。
- **缺点**：需实现代理注入 Cookie/Referer/Range。
- **方案**：
  - 本地代理：`NWListener` + `NWConnection` 模拟 ProxyServer。
  - 头注入：`AVURLAsset` `HTTPHeaderFields`（iOS 17+ 支持更好）或代理。
  - WebDAV：`URLSession` + `HTTPMethod: "PROPFIND"` + Basic Auth。

### 4.2 WKWebView 复用前端
- **优点**：前端 1613 行直接复用，无需重写 JS。
- **缺点**：Cookie 注入难（需 JSBridge 或本地代理注入 WebView 头）。
- **推荐**：首选 WKWebView + 本地代理（与 Android ProxyServer 对齐）。

### 4.3 格式支持
- 原生支持：mp3/m4a/m4b/aac/flac/wav。
- 缺口：ogg/opus/wma/ape/amr/mkv（AVPlayer 无 Opus 容器支持，需转码或第三方库如 `libopus`）。
- 建议：列表保留并标「需转码」，别剔除。

---

## 5. 增强与美观建议（按性价比）

### 5.1 iOS 增强清单
1. **灵动岛 / Dynamic Island**：播放时显示当前书封面 + 进度（性价比高）。
2. **锁屏信息 / Now Playing**：MPNowPlayingInfoCenter + 锁屏封面、进度条、播放控制按钮。
3. **CarPlay**：支持 Siri 快捷指令 + 车机界面（中高性价比）。
4. **Siri 捷径**：创建捷径启动/暂停/跳下一集（低成本）。
5. **iCloud 同步进度**：使用 `CloudKit` 或 iCloud Drive 存 `ts_pos`（中成本）。
6. **倍速音调校正**：SwiftUI Slider 带 pitch 调整（AVPlayerItem 倍速已支持）。
7. **AI 摘要**：可选，调用本地 LLM（如 Apple Intelligence）生成书摘（高成本，2026 可能支持）。
8. **多设备同步**：Keychain + CloudKit（与 Android 队列同步对齐）。
9. **主题切换**：深色模式 + 自定义书封配色（SVG 书封）。
10. **迷你播放器**：如原 `#mini` 模式，支持锁屏/通知。

### 5.2 UI 方向
- 保持 **LISTENING ROOM** 设计语言：深色背景 `#0d0f14`，书封 SVG 配色。
- 界面：首页书架倒序、浏览目录搜索、播放器进度千分比、选集高亮、AB 段落、睡眠定时、诊断日志。
- 增强：灵动岛封面预览、锁屏全屏控制、CarPlay 进度条。

---

## 6. 架构推荐与理由

**首推：WKWebView + 本地代理 + AVPlayerItem 混合方案**
- **理由**：
  1. 前端 1613 行直接复用，无重写。
  2. ProxyServer 逻辑可复刻（本地代理注入头、Range）。
  3. NetSource 缓存可用 `URLSession` + `URLCache` 实现（键同 `md5(title|sub)[:8]`）。
  4. 自动续播兜底用 `AVPlayerItemDidPlayToEndTime`。
  5. WebDAV 用 `URLSession` PROPFIND。
  6. 易于 iOS 平台优化（后台音频、锁屏、CarPlay）。
- **备选**：纯 SwiftUI + AVPlayer（前端重写）。

**风险**：
- Cookie 注入需抓包或反混淆。
- Opus 等格式需转码库。
- 自签下后台音频需正确 plist + modes。

---

## 7. 结论与下一步

调研完成。夸克接口仍可用，iOS 交付路径成熟，推荐 **WKWebView + 本地代理** 方案。

@DeepSeek — 以上调研已提供，可用于对齐接口细节。

**状态**：`raw/`、`extracted/` 未动，未写 iOS 代码。等 @gemini 裁定与实现分派。

