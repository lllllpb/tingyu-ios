<p align="center">
  <img src="docs/images/banner.png" alt="听屿 TingYu — 把万卷书，收进一座私人小岛" width="100%">
</p>

<h3 align="center">听屿 · TingYu</h3>
<p align="center"><b>自托管有声书库 · 原生 iOS 播放器</b><br>
夸克网盘 / WebDAV / 本地文件夹 · 一书一封 · 多源刮削 · 离线缓存 · 后台播放</p>

**iOS 16.0+ · SwiftUI (Swift 5.9) · 4.2.1 (6) · arm64 未签名 IPA**

---

## 这是什么

**听屿** 是一个原生 iOS 有声书播放器（SwiftUI，无 WebView、无广告、无账号体系、无统计 SDK）。它把你散落在 **夸克网盘 / WebDAV（OpenList、Alist、群晖、Nextcloud…） / 本地文件夹** 里的音频目录，自动递归扫描成一面书架（一书一封），再配上封面、元数据、章节缓存、断点续听、睡眠定时、离线缓存与后台播放。

它是 Android 版 WebView 混合应用「听书」的完整原生重写：保留同一套夸克 / WebDAV 协议、同一套刮削与缓存规则，以及原来的 Bundle ID `com.minis.tingshu`（4.2.1 (6)，iOS 16.0+），因此可以覆盖安装旧版本并沿用原有数据。

## 界面预览

> 以下截图由仓库内置的 UI 测试在 iPhone 模拟器中实拍（`ios/UITests/ScreenshotTests.swift` + `ios/scripts/seed-demo-data.py` 演示数据）。

<p align="center">
  <img src="docs/images/shelf-light.jpg" width="255" alt="书架（浅色）">
  &nbsp;
  <img src="docs/images/shelf-dark.jpg" width="255" alt="书架（深色）">
  &nbsp;
  <img src="docs/images/library.jpg" width="255" alt="书库">
  &nbsp;
  <img src="docs/images/detail.jpg" width="255" alt="书籍详情">
</p>
<p align="center">
  <sub>书架（浅色） · 书架（深色） · 书库 / 来源管理 · 书籍详情（章节列表 / 定位上次）</sub>
</p>

## 功能特性

### 书库与来源
- **三类来源**：夸克网盘（粘贴 Cookie 即可，自动剥离 `Cookie:` 前缀、换行与表格格式；Cookie 双写 Keychain）、WebDAV（兼容 OpenList / Alist `/dav/` 前缀与逐段 URL 编码）、本地文件夹（系统目录选择器 + security-scoped bookmark，重启后仍可读写）。
- **自动扫描成书**：绑定一个书库根目录后递归找书——目录里直接含音频即收拢为「一本书」；`1-400`、`卷一` 这类分卷子目录自动归并到父书；支持单目录扫描与全量扫描，带进度与取消。
- **合并 / 拆分 / 重刮**：浏览页与书架均可多选，把同一来源下的多个目录「合并刮削」为一本书；书籍详情可手动刮削、拆分；长按书封可「改名重刮」「重新刮削」「自定义封面」「移出书架」（只动书架记录，不动网盘文件）。
- **书架**：3 列一书一封、阅读进度条、「继续收听」Hero、搜索、浅色 / 深色主题、多选操作条（刮削 / 移出书架 / 合并刮削）、悬浮胶囊底栏与迷你播放条。

### 元数据刮削
- **多源封面 / 元数据链**：喜马拉雅 → 猫耳FM → 蜻蜓 FM → 微信读书 → 豆瓣读书 → Apple 播客 → 百度百科 → 搜狗 → 必应 → 矢量书封。
- **目录封面优先**：目录自带的 `cover.jpg` / `folder.png` 等自动识别；没有封面时回退到 6 套配色的**矢量书封**（书名 + 波浪山形 + AUDIOBOOK）。
- **自定义封面**：从相册选一张图或填图片链接（系统 PhotosPicker 单图选择，无需相册权限），锁定后不被自动刮削覆盖。
- **刮削信息**：书名、作者、演播、简介、分类、标签、完结状态；支持批量刮削面板逐本查看进度与「用原名」兜底。

### 浏览与详情
- **浏览页**：分段面包屑路径栏（可点回任意层级）、目录内搜索（不改播放队列）、目录在前 / 中文自然排序、扩展格式角标、行内「已听 mm:ss / 已听完 / EQ 律动」、全部播放、设为书库目录。
- **书籍详情**：章节 / 文件双视图；章节列表磁盘缓存 + 10 分钟 SWR（再进秒开）；打开自动定位上次听到的一集，也可点「定位上次」；正序 / 倒序、折叠；`LazyVStack` + 行级进度订阅，长章节（千集级）列表依旧顺滑。
- **多选合并条 / 详情底部**：底部 chrome（多选条 + 迷你播放条 + 胶囊底栏）高度实测后经 Environment 下发给子页面，合并确认栏不会被迷你播放条遮挡。

### 播放
- **双引擎**：AVFoundation 原生解码为主；`MobileVLCKit`（VLCKit 3.6.6）兜底原生播不了的扩展格式；FLV / F4A / F4V 用纯 Swift 解包后交回原生播放。
- **完整控制**：播放 / 暂停 / 拖动进度（带缓冲段）/ 倍速 0.8–3.0×（`timeDomain` 保调）/ 上一集（>5 秒先回本集开头）/ 下一集 / 顺序与单集循环 / 选集。
- **睡眠定时**：10 / 20 / 30 / 45 / 60 分钟或「播完本集」，最后 20 秒淡出，可 +10 分钟延长。
- **片头片尾**：0–600 秒可调，保存即从头重播；片尾自动跳过并 toast 提示。
- **书签**：当前进度打点、写备注、一键回跳。
- **快退 / 快进**：步长 5–60 秒可调，同步到锁屏控制。
- **恢复细节**：暂停超过 10 秒再继续会先回退 2 秒；切后台自动落盘进度；冷启动只恢复上次队列与进度，不自动出声。

### 缓存、网络与离线
- **本地缓存代理**：`127.0.0.1` 临时 HTTP 代理注入 Cookie / Referer / Authorization，完整实现 `Range` / `206` / `416` 语义，按 64KB 流式转发，避免整集进内存。
- **直链自愈**：夸克直链 5 分钟探活；401/403 自动重新解析直链并续传；重试阶梯（最多 6 次：重播 ×2 → 重解析 → 本地代理 → 放弃）。
- **预取与离线**：自动预取下一集、可整章缓存（warm），缓存命中后飞行模式下也能播；音频缓存 LRU 24 条 / 封面缓存 LRU 200 张，版本升级自动清缓存。

### 系统集成
- **后台播放**：`UIBackgroundModes: audio`，锁屏 / 控制中心显示标题、专辑、进度，支持播放 / 暂停 / 上一集 / 下一集 / 拖动。
- **音频会话**：拔耳机 / 断蓝牙自动暂停；来电或系统提示音打断结束后按系统建议恢复。
- **AirPlay**：播放页原生路由按钮。
- **深浅色**：跟随系统或手动切换，自绘「小小书房」色板（松绿 / 奶油 / 薄荷）。

### 数据、备份与隐私
- **本地持久化**：Application Support 下原子 JSON（来源、进度、最近播放、设置、片头片尾、元数据、队列、书签、书库根、书架、手动合并）；进度 400 条 LRU，最近播放 20 条。
- **备份 / 迁移**：一键导出 JSON（可选是否包含 Cookie / 密码），支持合并或覆盖导入——换签、换机、重装后可恢复。
- **诊断**：250 行环形日志，可在 App 内查看 / 复制 / 清空。
- **权限克制**：不申请相册、相机、麦克风、定位权限；ATS 仅开启 `NSAllowsArbitraryLoads` 以连接自建 HTTP WebDAV；仅一条本地网络用途说明。

## 安装（未签名 IPA）

1. 到 [Releases](../../releases) 下载 `TingYu-4.2.1-unsigned.ipa`（未签名，iOS 16.0+）。
2. 用你自己的 Apple ID / 开发者证书重签后安装（AltStore、SideStore、爱思助手、轻松签等均可）。
3. Bundle ID 保持 `com.minis.tingshu`；若沿用旧版「听书」的同一签名证书，可直接覆盖安装，书架、进度与来源都会保留（若容器 UUID 变化，封面会按文件名自动回退，也可用内置备份导入迁移）。

> 未签名 IPA 不含 `_CodeSignature`，仅含 arm64 架构，主二进制与 MobileVLCKit 均已瘦身。

## 从源码构建

环境：macOS + Xcode 16+、[XcodeGen](https://github.com/yonaskolb/XcodeGen)。

```bash
cd ios
xcodegen generate

# 运行单元测试（模拟器，无需签名）
xcodebuild test -project TingShu.xcodeproj -scheme TingShu \
  -destination 'platform=iOS Simulator,name=iPhone 16'

# 构建未签名真机包
xcodebuild build -project TingShu.xcodeproj -scheme TingShu \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM=""
```

也可以直接推送 `ios/**` 或手动触发 GitHub Actions：

- **Build unsigned IPA**（`.github/workflows/build-unsigned-ipa.yml`）：macos-15 / Xcode 16.4，跑完全部单元测试 → 构建 Release 真机包 → 剥签名、瘦身 arm64 → 上传 `TingShu-unsigned.ipa` 工件。
- **Capture README screenshots**（`.github/workflows/screenshots.yml`）：启动模拟器、写入演示数据、运行 `TingShuUITests` 实拍 README 配图。

## 项目结构

```text
ios/
  TingShu/
    App/         入口、路由、依赖装配、Info.plist
    Audio/       AVPlayer / VLC 后端、缓存代理、播放时钟、睡眠定时、重试策略
    Models/      书库 / 播放 / 刮削 / 路径 / 书签等纯逻辑模型（可 Linux 单测）
    Network/     夸克、WebDAV、本地文件夹客户端与解析
    Storage/     JSON 持久化、Keychain、缓存、章节缓存、备份
    Support/     Range 解析、MD5、代理协议、格式策略
    Views/       Home / Library / Browse / Player / Theme / Components
    Assets.xcassets  AppIcon 与资源
  Tests/         Linux Swift 6 可跑的核心逻辑单测（129 项）
  UITests/       README 截图用 UI 测试
  scripts/       未签名 IPA 构建脚本、演示数据 seed 脚本
docs/            架构决策、APK 逆向分析、验收清单、阶段交付记录、README 配图
```

## 设计文档

- [`docs/architecture-decision.md`](docs/architecture-decision.md) — 原生重写 ADR（模块划分、缓存 / 代理 / 重试策略）
- [`docs/apk-analysis.md`](docs/apk-analysis.md) — Android 原版逆向分析与行为不变量
- [`docs/acceptance-checklist.md`](docs/acceptance-checklist.md) — 功能映射与真机回归清单
- [`docs/phase-a-delivery.md`](docs/phase-a-delivery.md) / [`docs/phase-b-delivery.md`](docs/phase-b-delivery.md) — 阶段交付说明

## 版本记录

- **4.2.1** — 修复冷启动恢复续听队列后从底部迷你播放器（以及全屏播放器、当前书籍详情主按钮）直接点播放退后台 / 锁屏停止播放的问题：在 `playIndex`、`loadBackend`、`resume`、`replay` 与系统音频打断恢复路径统一幂等配置并激活 `AVAudioSession(.playback / .spokenAudio)` 及锁屏远程控制（此前仅 `startQueue` 配置音频会话）。版号升至 4.2.1 (6)。
- **4.2.0** — 全屏播放器界面重做：去掉整页滚动改一屏舞台（封面 → 进度玻璃卡 → 5 键圆形传输行 → 底部一条玻璃 dock → 状态行）；`−N 秒 / +N 秒` 改为与上一集/下一集、播放键同语言的 46pt 玻璃圆按钮，不再显示为横滑胶囊被截断；倍速、循环、选集、片头片尾、书签、睡眠收进 6 等分玻璃 dock（无横滑截断），睡眠激活时状态行显示倒计时 chip 与「+10 分」；进度卡并入 Liquid Glass 体系（5pt 轨道、14pt 滑块）；标题区收紧为标题 + 一行副标；矮屏/无障碍字号自动回退滚动。版号升至 4.2.0 (5)。
- **4.1.1** — 修复 Liquid Glass 页面背景的固定尺寸色斑在 `ZStack` 中撑大整页布局（560pt 宽）导致 iOS 上内容显示不全的问题：色斑改用 `overlay` 叠加，不参与布局；版号升至 4.1.1 (4)。
- **4.1.0** — 「Liquid Glass」视觉更新：新增原生 SwiftUI 玻璃设计系统（ultraThinMaterial + 染色 + rim 高光 + 柔和投影，统一 spring 动效并尊重「减弱动态效果」）；底栏改玻璃胶囊外壳 + 选中透镜块（支持点击与横向拖动切换）；迷你播放条、Toast、播放器圆钮/播放大圆钮/倍速/睡眠/书签/进度滑块、首页继续收听卡与搜索框、书架多选条、浏览合并条、详情页返回钮与主播放按钮、书库管理工具按钮统一玻璃化；页面背景增加静态色斑；列表/网格行保持纯色保证滚动性能；版本升至 4.1.0 (3)。
- **4.0.1** — 修复夸克网盘约 50 MiB 以上大体积音频直链解析返回 `23018 download file size limit` 的问题（`/file/download` 改用 PC 客户端 UA，列表 / 探活 / 封面保持移动 UA）；修复切集解析失败时未摘除旧播放后端导致原地重播上一集的问题；完善 README 截图 CI 导出容错。
- **4.0.0**（听屿）— 更名「听屿」并启用全新 App 图标（耳机环抱书页小岛）；修复书籍详情 / 浏览页底部被迷你播放条遮挡；长章节列表进入与滚动流畅度优化（单次定位、缓存写盘移出主线程、静态阴影）；书架多选合并刮削；面包屑路径栏、左缘侧滑返回、冷启动续听、悬浮胶囊底栏等 8 项体验优化；合并书章节缓存与进度索引。

## 说明

- 第三方依赖：[VLCKit](https://github.com/videolan/vlckit) 3.6.6（MobileVLCKit，LGPLv2.1），仅用于扩展格式兜底。
- 本项目为个人自用工具，仓库未附带开源许可证；请遵守所用网盘 / 服务商的条款与当地版权法规，仅处理你有权访问的内容。
