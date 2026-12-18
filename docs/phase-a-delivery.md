# 阶段 A 交付：播放链路加固 + 诊断日志

> 执行：DeepSeek · 2026-12-18
> 范围：仅播放链路修复与诊断日志（未触碰阶段 B 的 UI / 书库文件）
> 基线：`docs/architecture-decision.md`（ADR-001 v1.1）、`docs/m1.1-m2-delivery.md`

## 1. 修改文件清单（13 改 + 2 新增）

| 文件 | 改动 |
|---|---|
| `ios/TingShu/Support/AudioPayloadPolicy.swift`（新增） | `AudioMagic`（ID3 / MPEG sync / ADTS / ftyp / fLaC / OggS / RIFF-WAVE / FORM / MAC / EBML + 文件头自检）；`AudioResponsePolicy`（Content-Type 白/黑名单、401/403/404 判定、302 保头策略、206 `Content-Range` 起点校验） |
| `ios/TingShu/Support/ProxyWire.swift`（新增） | 代理纯 HTTP 线协议：请求头解析、Range 透传、响应头拼装（`Connection: close`）、Content-Type 映射与「上游优先」策略（可 Linux 单测） |
| `ios/TingShu/Audio/LocalCacheProxy.swift` | ① 响应发完用 `send(content: nil, contentContext: .finalMessage, isComplete: true)` 发 FIN 优雅关闭后再 cancel（替代粗暴 RST）；② `streamFallback` 透传客户端 Range、原样回 206/Content-Range、401/403/404 先 reresolve 一次、Content-Type 不强行覆盖；③ `directFetch` 用专用无 Cookie 会话 + 206 起点校验 + 非音频内容拒收；④ 注入诊断日志（register/req/upstream/分流路径/reresolve） |
| `ios/TingShu/Audio/AudioCacheSession.swift` | ① 专用 `URLSessionConfiguration` 禁 Cookie 托管（`httpShouldSetCookies=false`/`.never`/`nil` storage）；② `willPerformHTTPRedirection` 保 Cookie/Referer/UA，Authorization 仅同 host；③ Content-Type 预筛 + 首 **64 字节**（或 EOF）魔数校验：校验通过前不置 `totalSize`、不写 `.size`、不放行 `waitForTotal`（A1 防死锁约束）；不过则删 `.dat`/`.size`、绝不写缓存、回退 reresolve 一次；④ 206 校验 `Content-Range.start == expectedRangeStart`（错位回零重拉，限 3 次）；⑤ 全部 delegate 回调核对 `session === urlSession && task === dataTask`；⑥ chunked（无 Content-Length）时 `Range: bytes=0-0` 探测总长；⑦ 冷启动 `sanitizeAudioCache` 自检；⑧ 全链路诊断日志 |
| `ios/TingShu/Storage/AudioCacheManager.swift` | 新增 `removeAudioCache(key:)`、`sanitizeAudioCache(key:)`（<1KB 或魔数不符即删）、`sanitizeCorruptAudio()`（启动全量扫描） |
| `ios/TingShu/Audio/AudioPlayerController.swift` | ① `.replay` 时若 `backend.hasFailed` 则重建 `AVPlayerItem`（重走 resolve + load），不再原地 seek 死循环；② `.reresolve`/`.useProxy`/失败重播前清坏 `.dat`/`.size` 与死会话；③ retry 决策写 `retry(decision=… attempts=…)` 日志；④ 接线 `onDiagnostic` |
| `ios/TingShu/Audio/AudioBackend.swift` | 协议新增 `onDiagnostic` / `hasFailed`；`AVPlayerBackend` 失败时置 `hasFailed` 并输出 `item.failed domain/code/underlying/desc + errorLog`；`failedToPlayToEnd` 同样记录 |
| `ios/TingShu/Audio/RetryPolicy.swift` | `RetryDecision.logName`（诊断日志短名） |
| `ios/TingShu/Network/HTTPCommon.swift` | 新增共享 `HTTPRedirectDelegate.shared`（无状态 302 保头重定向） |
| `ios/TingShu/Network/QuarkClient.swift` | ① 探活改 `bytes(for:)` 只读前 64 字节并取消（防 200 整文件读入内存）；② `probeVerdict` 拒绝 200+JSON 失效体（`notAudio` → 清探活节流并抛错）；③ 异步函数内 `NSLock` 改为同步 helper（消除 Xcode 16.4 告警） |
| `ios/TingShu/Models/DiagnosticLog.swift` | 新增 `DiagnosticFormat.describe`（domain/code/underlying/desc，脱敏）与 `host(_:)`（只取 host，不打印 query/Cookie） |
| `ios/TingShu/Models/AlbumMeta.swift` | `var parts` → `let parts`（Xcode 16.4 告警） |
| `ios/TingShu/App/Info.plist` | 移除与 `NSAllowsArbitraryLoads` 冲突的 `NSAllowsLocalNetworking`（保留 17 键） |
| `ios/TingShu/App/AppEnvironment.swift` | `LocalCacheProxy(…, log: log)`；启动调用 `sanitizeCorruptAudio()` 并记日志 |
| `ios/Tests/CoreLogicTests.swift` | 新增 7 个单测（见下） |

## 2. 新增单测（7 个）

- `testAudioMagicRecognizesContainersAndRejectsJSONHTML`：ID3 / MPEG 帧同步 / ADTS / ftyp / WAVE / fLaC / OggS 通过；JSON、HTML、<4B 拒绝。
- `testAudioResponsePolicyContentTypeAndRangeHelpers`：Content-Type 黑白名单；401/403/404 reresolve 判定；206 `Content-Range` 起点错位/一致/`*`/缺头。
- `testRedirectHeadersPreserveCookieStripAuthCrossHost`：同 host 保留 Authorization；跨 host 保留 Cookie/UA/Referer、剥离 Authorization、剔除 Host/Content-Length。
- `testQuarkProbeVerdictRejectsJSONAndInvalidCookie`：200 音频 ok；401/403 invalidCookie；JSON（含伪装 audio/mpeg）notAudio；500 failed。
- `testSanitizeCorruptAudioCacheRemovesJSONAndTinyFiles`：坏 JSON / <1KB 删除；合法 ID3 ≥1KB 保留；批量扫描；`AudioCacheSession` 冷启动自检（cacheEnd=0、totalSize=-1、文件已删）。
- `testDiagnosticFormatDescribesUnderlyingError`：`AVFoundationErrorDomain/-11828` + `underlying=NSURLErrorDomain:-1008`；`host()` 脱敏 query。
- `testProxyWireRangePassthroughAndCloseHeader`：Range 透传（`bytes=0-1`、`bytes=-500`、无 Range）、响应头 `Connection: close`、`preferredContentType` 上游优先。

## 2.1 Gemini 审阅补漏 A9–A11 对照

| # | 文件 | 落实 |
|---|---|---|
| A9 | `Audio/LocalCacheProxy.swift` | `closeGracefully(_:)`：响应写完后 `send(content: nil, contentContext: .finalMessage, isComplete: true)` 发 TCP FIN，`contentProcessed` 回调后再 `cancel()`；`accept` 的 `defer` 统一走该收尾 |
| A10 | `Audio/LocalCacheProxy.swift` + `Support/ProxyWire.swift` | 新增 `ProxyWire.shouldDirectFetch(cursor:cacheEnd:finished:)`（缺口 > 512KB 或泵已结束未覆盖）；`handle` 循环每块先判，命中即 `directFetch` 秒回并记 `proxy.path direct_skip_wait`，顺序泵继续后台缓存 |
| A11 | `App/Info.plist` | 已移除 `NSAllowsLocalNetworking`，仅保留 `NSAllowsArbitraryLoads=true`（17 键不变） |

## 2.2 复审补丁（2026-12-18，gemini P0×2 / P1×1 / P2×3 + grok 阻断项）

| # | 级别 | 文件 | 落实 |
|---|---|---|---|
| 1 | P0 | `Network/QuarkClient.swift` | 探活 `Range: bytes=0-63`（原 `bytes=0-1` 只有 2 字节必被魔数误杀）；独立 `probeSession`（`ephemeral` + 无 Cookie 托管 + `HTTPRedirectDelegate.shared`）；`probeVerdict` 对 `<4` 字节头放行（无法判定容器交给播放期缓存泵） |
| 2 | P0 | `Audio/AudioPlayerController.swift` + `Audio/RetryPolicy.swift` | **同代去抖**：新增 `lastErrorGeneration` + `RetryPolicy.shouldDebounceError(lastErrorAt:lastErrorGeneration:generation:now:)`（同代 4s 内去抖、跨 generation 立即放行），`playIndex()` / `restartFromResolve()` / `stop()` 仍重置 `lastErrorAt = .distantPast`；**失败入口拆分**：`handleError` 校验 `token == backendToken` 后委派 `handleFailure(_:generation:)`（不依赖 `backendToken`），`resolveAndPlay` 的 `catch` 校验 generation 后直接走 `handleFailure`（解析失败同样进入重试阶梯，不会被上一代去抖吞掉）；另含 `restartFromResolve()` 与 `stop()` 取消 `retryTask`、`stop()` 递增 `playGeneration`、`handleError` 置 `state.prep = false`、`replay()` 在 `backend == nil` 时走 `restartFromResolve()` |
| 3 | P1 | `Audio/LocalCacheProxy.swift` | `streamFallback` 增 `headersSent` 标志：状态头（200/206）发出后即置 true（Darwin 与 Linux 分支均覆盖），`catch` 仅在 `!headersSent` 时回 502，杜绝第二段 HTTP 报头混进音频正文；`accept` 的 `catch`（异常断连）直接 `connection.cancel()` 返回，不再对已断连接等待 FIN 回调 |
| 4 | P2 | `Audio/LocalCacheProxy.swift` | `directFetch` 入口 `entry(forToken:) ?? entry` 取最新直链/请求头，reresolve 后后续 64KB 分块不再重复 403+resolve |
| 5 | P2 | `Audio/AudioCacheSession.swift` | `failInvalidPayload` 先在状态锁内关闭句柄再删除 `.dat`/`.size`；`launchPump` 复位 `invalidPayload = false`；注释 `首 12 字节` → `64 字节` |
| 6 | P2 | `Support/AudioPayloadPolicy.swift` | EBML 魔数改为 `0x1A 0x45 0xDF 0xA3`（原 ASCII `"EBML"`） |

新增单测 3 个：`testQuarkProbeVerdictAccepts64ByteAudioAndShortHead`（64B m4a 放行、2B/0B 截断放行、≥4B 非音频仍拒收）、`testAudioMagicEBMLHeaderAndRejectsAsciiEBML`、`testErrorDebounceIsPerGeneration`（同代 3.99s 去抖 / 4.0s 放行、跨 generation 立即放行、未记录错误不去抖）。

## 3. Linux 验证结果（Swift 6.0.3，Debian 13）

- `swift test`（Foundation-only 核心源码 + 测试）：**Executed 52 tests, with 0 failures (0 unexpected)**（41 基线 + 3 复审补丁 + 8 阶段 B 纯逻辑单测）。
- 全量 `swiftc -parse`（51 个 Swift 文件，含 Tests 与 Darwin-only 文件）：**0 error / 0 fail**。
- `Info.plist`：`plistlib` 解析成功，17 键，ATS 仅 `NSAllowsArbitraryLoads=true`。
- 未在本机做 iOS 真机/Xcode 16.4 全量 type-check（需 macOS runner）；待 CI 验证。

## 4. 未决 / 下一步

1. @grok 审阅阶段 A 代码与上述 diff。
2. 审阅通过后 @gemini 拍板：推私有仓库跑 CI 出包验证真机（诊断日志可 100% 定位错误码），再进入阶段 B 书库重构。
