# M1 交付说明（工程骨架 + 核心引擎）

> 交付：DeepSeek · 日期：2026-12-18 · 对应裁定：[`docs/architecture-decision.md`](architecture-decision.md) M1 行
> 验收清单：[`docs/acceptance-checklist.md`](acceptance-checklist.md)

## 1. 交付物

工程根：`ios/`（`project.yml` + `TingShu/` + `Tests/` + `.github/workflows/` + `scripts/`）

```
ios/
├── project.yml                              XcodeGen 工程描述（iOS 16.0+，零三方依赖，无受限 entitlements）
├── scripts/build-unsigned-ipa.sh            本地 Mac 一键构建 Payload/TingShu.app → TingShu-unsigned.ipa
├── .github/workflows/build-unsigned-ipa.yml GitHub Actions（macos-15）：xcodegen → 单测 → 无签名 iphoneos 构建 → 打包 IPA → artifact
├── TingShu/
│   ├── App/        Info.plist（UIBackgroundModes: audio、ATS 放行、无权限）、TingShuApp.swift（M1 最小宿主）、AppEnvironment.swift
│   ├── Models/     Source.swift、MediaItem.swift、AlbumMeta.swift、PlaybackModels.swift、DiagnosticLog.swift
│   ├── Storage/    PersistenceStore.swift、AppStore.swift、KeychainHelper.swift、AudioCacheManager.swift、BackupManager.swift
│   ├── Network/    HTTPCommon.swift、QuarkParsing.swift、QuarkClient.swift、WebDAVParsing.swift、WebDAVClient.swift、
│   │               LocalFolderClient.swift、BaikeScraper.swift、MediaResolver.swift
│   ├── Audio/      PlaybackPolicy.swift、RetryPolicy.swift、AudioBackend.swift、AudioCacheSession.swift、
│   │               LocalCacheProxy.swift、AudioPlayerController.swift、SleepTimerController.swift
│   └── Support/    MD5.swift（纯 Swift MD5）、HTTPRangeParser.swift
└── Tests/          CoreLogicTests.swift（27 个用例）
```

规模：29 个 Swift 文件 / 4,853 行（含测试 462 行）。

## 2. 关键实现要点（与 `apk-analysis.md` 对齐）

- **缓存键**：`AudioCacheManager.cacheKey(title:sub:) = md5("title|sub")` 前 8 字节 hex（16 字符），与直链 URL 无关；音频/封面各 24 个 LRU（按 mtime 淘汰），版本变化（`CFBundleShortVersionString+CFBundleVersion`）清空缓存。
- **本地代理**：`LocalCacheProxy` 绑 `127.0.0.1:<随机端口>`，`/s/<token>` 注入 Cookie/Referer/Authorization，透传 `Range` 并返回 206 + `Content-Range`；上游 401/403/404 时用 `ResolveRef`（夸克 `fid+cookie` / WebDAV `base+user+pass+path`）重解析并重试一次；条目表 500 条 FIFO。
- **缓存泵**：`AudioCacheSession` 等价 `NetSource`——`Range: bytes=<cacheEnd>-` 顺序追加到 `.dat`，`Content-Range` 解析总长写 `.size`，服务端忽略 Range 返回 200 时清零重下，失败重试 5 次 × 300ms；读取端 `waitForData` 按 offset 轮询等待（30s 超时）+ 直连 Range 兜底。
- **11 项行为不变量**全部有代码落点（见 `acceptance-checklist.md` §2）且纯规则层可单测：续听判定、`startPosition`、片尾 `outroArmed` 保护与触发、暂停 >10s 回退 2s、上一集 >5s 回 0、`loop=one`、重试阶梯（1.6s 观察 → 原地重播×2 → 重解析 → 代理 → 放弃，attempts 上限 6）、睡眠最后 20s 淡出（总时长 >40s 才淡）与「播完本集」。
- **格式不缩水**：`AudioExt.all` 保留全部 13 项；`mp3/m4a/m4b/aac/flac/wav/mp4` 走 `AVPlayerBackend`；`ogg/opus/wma/ape/amr/mkv` 通过 `UnsupportedFormatBackend` 明确报错（提示二期 SFBAudioEngine），列表条目不删除。`AudioBackend` 协议即二期接入点。
- **存储防换签丢数据**：8 份原子 JSON（Application Support/TingShu）+ Keychain（无 access group）+ UserDefaults `p_<cacheKey>` 进度镜像 + 一键 JSON 导出/导入（`includeSecrets` 控制是否带 Cookie/密码）。
- **MPNowPlaying / 远程控制**：`MPNowPlayingInfoCenter`（标题、专辑、时长、速率、封面）+ `play/pause/toggle/next/prev/skip×2/changePlaybackPosition`；`AVAudioSession(.playback, mode: .spokenAudio)`；打断后按 `.shouldResume` 恢复；拔耳机暂停。

## 3. 已执行的真实验证

环境：本沙箱为 Linux（Debian 13 / x86_64），无 Xcode。为做真实编译与单测，临时在 scratch 安装 Swift 6.0.3 Linux 工具链（`/home/agent/.hermes/cache/scratch/swift`），把 **Foundation-only** 文件组成 SwiftPM 包编译运行：

| 验证 | 命令/对象 | 结果 |
|---|---|---|
| 核心库编译 | 14 个文件（MD5/HTTPRangeParser/Models×5/PlaybackPolicy/RetryPolicy/PersistenceStore/AudioCacheManager/HTTPCommon/QuarkParsing/WebDAVParsing）`swift build` | `Build complete!` |
| 单元测试 | `swift test`（17 个用例） | `Executed 17 tests, with 0 failures` |
| 网络/会话层编译 | 追加 `QuarkClient` / `WebDAVClient` / `BaikeScraper` / `AudioCacheSession` 后再 `swift build` | `Build complete!` |
| Info.plist | `python3 plistlib` 解析 | 16 键；`UIBackgroundModes=['audio']`；`NSAllowsArbitraryLoads/NSAllowsLocalNetworking=true` |
| Swift 结构检查 | 括号/花括号平衡脚本 | 全部 29 文件平衡 |
| YAML 结构检查 | tab/缩进/冒号启发式（workflow 的 shell 块除外） | `project.yml` 通过 |

过程中真实修掉的 4 个问题（记录以便复核）：
1. `AppInfo.versionLine` 写成 `static let` 计算属性 → 改 `static var`（编译器报错）。
2. `HTTPRangeParser.parseContentRange("bytes */777")` 先按 `/` 拆导致返回 nil → 先处理 `*/` 分支。
3. `LocalCacheProxy.streamFallback` 里局部变量 `request` 与参数同名（遮蔽编译错误）→ 改 `urlRequest`。
4. `AudioPlayerController` 的 `sleepTimer.onTick/onExpire` 闭包跨 actor 调用 → 包 `Task { @MainActor in }`。

## 4. 未验证项（需 macOS + Xcode）

沙箱无法编译依赖 iOS SDK 的文件，需在 `macos-15` runner 或本机 Xcode 运行 `bash ios/scripts/build-unsigned-ipa.sh` / 推 CI 验证：

- `TingShuApp.swift`、`AppEnvironment.swift`（SwiftUI/Combine）
- `AudioBackend.swift`、`AudioPlayerController.swift`、`SleepTimerController.swift`（AVFoundation/MediaPlayer/UIKit）
- `LocalCacheProxy.swift`（Network.framework）
- `LocalFolderClient.swift`（security-scoped bookmark）
- `AppStore.swift`、`BackupManager.swift`、`KeychainHelper.swift`（Combine/Security）
- `Tests/CoreLogicTests.swift`（含 `@MainActor` 用例）

首次 CI 预计可能只需少量签名/API 细节修补（例如 `NWListener` 回环绑定参数、`MPRemoteCommand` 闭包返回类型）。

## 5. 复现 Linux 纯逻辑验证（可选）

```bash
# 工具链
mkdir -p /tmp/swift && cd /tmp/swift
curl -fsSL -o swift.tar.gz https://download.swift.org/swift-6.0.3-release/ubuntu2404/swift-6.0.3-RELEASE/swift-6.0.3-RELEASE-ubuntu24.04.tar.gz
tar xzf swift.tar.gz && mkdir -p libs && ln -sf /usr/lib/x86_64-linux-gnu/libncursesw.so.6 libs/libncurses.so.6
export PATH=/tmp/swift/swift-6.0.3-RELEASE-ubuntu24.04/usr/bin:$PATH LD_LIBRARY_PATH=/tmp/swift/libs

# 取 Foundation-only 源文件（见本文件 §3 表格）到 SwiftPM 包后：
swift build && swift test
```

## 6. 下一步（M2，待 gemini 审阅 M1 后派单）

1. 审阅 M1 代码 → 通过后在 CI / 本机 Xcode 编译出 `TingShu-unsigned.ipa` 并回传首次编译报错修补。
2. `Views/`：Theme（`#f4f3ed/#244d3d`、`#111914/#bfd4a4`）、Home（LISTENING ROOM / 继续收听 hero / 我的书架）、Browse（面包屑/搜索/定位当前/批量刮削）、Player（封面、缓存段进度条、倍速、药丸行、AirPlay 路由按钮）、迷你条、全部弹层（选集、片头片尾、睡眠、书签、来源编辑、备份恢复、诊断）。
3. 封面下载/降采样写入 `cache.coverFile`、播放中禁删本地源守卫、8 项一期增强 UI 接线。
