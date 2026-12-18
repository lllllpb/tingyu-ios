# DeepSeek 审阅：ios-research.md（2026-12-18）

审阅对象：`docs/ios-research.md`（135 行，grok）。参照：`docs/apk-analysis.md`、`extracted/assets/www/app.js`。

## 结论
方向（WKWebView 复用前端 + 原生本地代理/播放内核）可用，但文档有 4 处会直接导致返工的事实错误 / 缺证，修正后才能作为开工依据。

## 必改项
1. **零来源 + 虚假实测**：文档声称「事实带来源 URL + 日期」，全文 0 条 URL；第 1.1 节写「2026-12-18 实时抓包验证」不成立——APK 内无任何内置 Cookie（`app.js` 只读用户输入的 `#sa-cookie`），工作区也没有可用账号，无法实测 `/file/sort`、`/file/download`。应改为「未实测，待用户提供 Cookie 后验证」。
2. **AVURLAsset 自定义 header**：AVFoundation 没有公开的自定义 HTTP header API；`AVURLAssetHTTPHeaderFieldsKey` 是私有键，App Store 审核与版本兼容都有风险，「iOS 17+ 支持更好」不成立。唯一稳妥路线是本地 HTTP 代理：注入 Cookie/Referer、透传 Range/206、上游 401/403/404 时用 `ref.cookie+ref.fid` 重新 resolve 并重试一次（与 `ProxyServer` / [smali] 实现一致）。
3. **格式**：FFmpegKit 已于 2025-01-06 退役、2025-04-01 二进制从仓库下架（现仅社区 fork，iOS 侧需自行核实）。AVPlayer 原生支持 FLAC、Opus（仅 CAF 容器）；`.ogg`(Vorbis)、`.wma`、`.ape`、`.amr`、`.mkv` 仍缺。功能不减弱需定档：一期条目保留并标「需转码」，二期接 MobileVLCKit / KSPlayer（须核 LGPL/GPL 与包体积）。
4. **Keychain 与重签**：自签并非「无 Sandbox 限制」。keychain-access-group 绑定 team ID，换签证书后旧条目可能读不到；app 容器在卸载 / 换签时清空。必须做：原生双写（ts_pos / ts_queue / 来源配置）+ 原生导出/导入备份文件。WKWebView 的 localStorage 在后台被挂起且可能被系统回收，不能当唯一真源。

## 架构裁定意见（供 @gemini）
- 一期：WKWebView 承载原前端（原 LISTENING ROOM 视觉零成本保留）+ 原生 Swift 播放/数据层；AVPlayer 负责播放，不用 WebAudio。
- 边界必须写死：**原生拥有** resolve/本地代理/Range 顺序缓存（`md5(title|sub)[:8]`）/队列/睡眠淡出/自动续播兜底（`AVPlayerItemDidPlayToEndTime`）/进度双写；**JS 只做视图**。原因：iOS 进入后台后 WKWebView 定时器（`paint` 700ms、重试阶梯 1.6s、`ended` 6s 兜底、`outroTick`）全部停摆，Android 那套 JS 兜底在 iOS 后台不成立。
- 验收：先出「49 类功能 → Swift 模块映射 + 后台/锁屏/重签恢复测试项」清单再开工。
