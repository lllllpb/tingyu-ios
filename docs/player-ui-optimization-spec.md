# 听屿 · 全屏播放器界面优化实现单（player-ui-optimization）

状态：已实现（v4.2.0，仅改 `ios/TingShu/Views/Player/PlayerView.swift`）。
触发：admin 反馈「下方 −15 秒、+30 秒 和主页面有点突兀，把整个播放器界面优化一下」。

## 诊断（按当前实现）

1. 整页是 `ScrollView` 里 7 段等权堆叠（封面玻璃卡 / 标题组 / 进度卡 / 控制行 / 胶囊横滑行 / PlayerExtraRow / queueTip），段距 18，总高约 760pt，iPhone 上必须滚动才能看全，首屏像「半截页面」。
2. `−15 秒`、`+30 秒` 是两个文字胶囊，夹在进度卡下方、横滑行最左，和上一集/下一集/播放的**圆形按钮语言**不一致；同排胶囊宽度不等，且横滑行右侧「片头片尾」被切半，截断处正是「突兀」的主要来源。
3. 进度卡仍是旧的 `palette.card` + `line` 描边圆角矩形，没进 Liquid Glass 体系，和其他控件不是一套材质。
4. `PlayerExtraRow` 又起一行胶囊（书签 / 睡眠倒计时 / +10 分 / AirPlay），与胶囊横滑行重复，功能分组混乱。
5. 标题区三行（标题 / 书房 / 作者演播）堆叠，间距松散。

## 定稿方案

目标：**一屏舞台（不滚动）**，主次三层——封面舞台 → 传输主控制（圆形玻璃）→ 底部次级 dock（一条玻璃导轨）+ 静默状态行。

### 1. 一屏布局（去掉整页 ScrollView）

- `body` 改为 `ZStack { Theme.pageBackground(p).ignoresSafeArea(); stage }`（保留 `.offset(y:)`、`dismissDrag`、`.toolbar(.hidden)`、`.sheet` 不变）。
- `stage` 用 `GeometryReader { geo in ... }`：
  - `compact = geo.size.height < 700 || dynamicTypeSize.isAccessibilitySize`
  - `compact` 时放进 `ScrollView(showsIndicators: false)` 兜底；否则固定 `VStack(spacing: 0)` 不滚动。
  - 固定版结构：`topbar` → `Spacer(minLength: 6)` → `artSection` → `trackSection` → `Spacer(minLength: 10)` → `bottomBlock`（进度 + 传输 + dock + 状态行），整体左右 padding 20，底部 padding 10。
- 封面区：`BookCoverView(..., cornerRadius: 22)` `.frame(maxWidth: 258, maxHeight: 258)`，外 `padding(12)` + `glassSurface(.rounded(28), tint: 0.30, elevation: .card)`，居中。播放/暂停只做 `scaleEffect(playing ? 1.0 : 0.985)` 的柔和变化（保留现行动画时长 0.4）。
- 换歌时封面/标题淡入：`.animation(.easeInOut(duration: 0.22), value: player.state.title)` + `.contentTransition(.opacity)`（仅 iOS 16 API，勿用 iOS 17 的 symbolEffect）。

### 2. 进度卡（进玻璃体系）

- `PlayerProgressView` 背景由 `RoundedRectangle.fill(palette.card) + strokeBorder(line)` 改为 `glassSurface(.rounded(22), tint: 0.30, elevation: .chrome)`；内边距水平 16、垂直 12。
- 轨道高度 4→5（三胶囊：`line` / `accent.opacity(0.28)` / `accent`），拖动区高度保持 28。
- 滑块 12→14：`.ultraThinMaterial` + `accent.opacity(0.85)` + `Glass.rimGradient` 描边，拖动时放大到 1.3（`18/14`，替换原 16/12），投影不变。
- 时间标签 11pt `monospacedDigit()`，当前时间用 `palette.text2`、总时长 `palette.text3`。
- 拖动逻辑（`dragPos`、`seek`、`reduceMotion`、`clock` 订阅）**逐行保留**。

### 3. 传输主控制行（5 键，圆形，等距）

顺序：`上一集` · `−N 秒` · `播放/暂停` · `+N 秒` · `下一集`

- 4 个侧键：`frame(width: 46, height: 46)`，`.glassSurface(.circle, tint: 0.35, elevation: .chrome)`，`.buttonStyle(GlassPressStyle())`。
  - 上一集/下一集用 SF Symbol `backward.end.fill` / `forward.end.fill`（19pt semibold，`p.text`）。
  - 快退/快进键内用文字 `Text("−\(Int(store.settings.stepBack))")` / `Text("+\(Int(store.settings.stepForward))")`，**13pt bold `monospacedDigit()`**，`p.text`。不要用 `gobackward.15` 这类固定数字 SF Symbol——设置项可选 5/10/15/30/45/60，必须跟随设置。
- 播放键：68pt `glassAccent(.circle, elevation: .card)`，图标/缓冲 spinner 逻辑原样保留。
- 布局：`HStack(spacing: 8)` + 每个按钮套 `.frame(maxWidth: .infinity)`，保证 SE 宽度（320pt）也不挤。
- 移除 `controlsSection` 里的倍速胶囊和 `SleepButtonView`（都移到 dock）。

### 4. 次级控制 dock（一条玻璃导轨，不横滑、无截断）

- 容器：`HStack(spacing: 0)` 内 6 等分项，整体 `padding(.vertical, 8)`，`.glassSurface(.capsule, tint: 0.35, elevation: .chrome)`。**单个**玻璃表面，项内不再各自加 glass。
- 6 项（每项：`VStack(spacing: 4)` = 14pt semibold 图标 + 10.5pt medium 文字，`.lineLimit(1).minimumScaleFactor(0.8)`；每项 `frame(maxWidth: .infinity)` + `contentShape(Rectangle())`）：
  1. 倍速：图标 `gauge.with.dots.needle.33percent`（若当前部署的符号不可用，退回 `speedometer`）；文字 `TSFormat.speed(player.state.speed)`；action `player.cycleSpeed()`；accessibilityLabel「倍速」。
  2. 循环：图标 `repeat`；文字 `store.settings.loop == .one ? "单集循环" : "顺序播放"`；action `player.toggleLoop()`；accessibilityLabel 同文字。
  3. 选集：图标 `list.bullet`；文字「选集」；action `sheet = .chapters`。
  4. 片头片尾：图标 `scissors`；文字「片头片尾」；action `sheet = .ab`。
  5. 书签：图标 `bookmark`；文字「书签」；action `sheet = .bookmarks`。
  6. 睡眠：图标 `timer`；文字 active 时 `TSFormat.mmss(sleepTimer.remaining)`（或 `stopAfterEpisode` 时「播完停」），非 active 时「睡眠」；active 时图标与文字用 `p.accent`；action `sheet = .sleep`；accessibilityLabel「睡眠定时」。
- 相邻项之间加 1pt 竖分隔：高 22，`p.line.opacity(0.6)`，仅 5 条，不参与等分宽度（用 `.overlay` 或 HStack 中插入）。
- 每项 `.buttonStyle(GlassPressStyle())`。
- **删除** `pillsSection` 与 `pill(_:_:_:action:)` 方法。

### 5. 状态行（合并 queueTip / Sleep / AirPlay）

- `HStack(spacing: 8)`，固定 `.frame(height: 28)`，位于 dock 下方：
  - 睡眠 active：左侧 `HStack(spacing: 6)` = 可点 chip（`moon.zzz.fill` + 睡眠文字，`p.accent`，action `sheet = .sleep`；沿用 `SleepButtonView` 的 label 语义）+ `+10 分` 小胶囊按钮（`p.onAccent` 文字 + `p.accent` 填充，action `player.extendSleep()`，label「延长 10 分钟」）。
  - 睡眠非 active：左侧显示原 `queueTip` 文案（`第 3 / 120 集 · 片头 15s`，11.5pt `p.text3`，`lineLimit(1)`）。
  - 右侧 `Spacer()` + `AirPlayRouteButton(tint: p.text)`。
- 删除 `PlayerExtraRow` 与 `queueTip(_:)` 独立行（文案迁到状态行），`SleepButtonView` 不再作为独立控制行成员（可删或仅保留状态行内样式，不留无引用类型）。

### 6. 标题区（收紧）

- 标题 22pt bold，`lineLimit(2)`，`minimumScaleFactor(0.7)`，居中。
- 副标合并为一行：`[folderName, currentBookMeta]` 去除空值后用 `" · "` 连接，12.5pt `p.text2`，`lineLimit(2)`，居中。减少一行高度。
- 错误段（`player.state.err` + 「复制日志」按钮 + accessibilityLabel 不变）原样保留在标题组下方，仅上下 padding 收到 2/4。

### 7. 禁止改动

- 不动 `AudioPlayerController`、`AppRouter`、`AppStore`、播放与切集逻辑、`dismissDrag`、`router.closePlayer()`。
- 不动 `LiquidGlass.swift` 的既有 API 与口径；本单只用现成 `.glassSurface` / `.glassAccent` / `GlassPressStyle`。
- 既有 accessibilityLabel 全保留：收起播放器、更多选项、倍速、睡眠定时、播放、暂停、复制诊断日志、关闭等；新增按钮同理标注。
- 列表行不加玻璃、不加横滑截断、不改 Bundle ID / 版本号 / `Info.plist`。
- 不 commit / 不 push；不动 `dist/`。

## 验收（DeepSeek 完成后回报）

1. `swiftc -parse`（Swift 6.0.3，覆盖全部 Swift 文件）`parse_fail=0`；`ios/Tests` 129 项测试 0 失败；`git diff --check` rc=0。
2. `git diff --stat` 仅包含 `ios/TingShu/Views/Player/PlayerView.swift`（若动 `LiquidGlass.swift` 需说明理由）。
3. 静态核对：`grep -n "pillsSection\|PlayerExtraRow\|SleepButtonView\|ScrollView(.horizontal" PlayerView.swift` 无残留（compact 兜底 ScrollView 除外）；`grep -n "stepBack\|stepForward" PlayerView.swift` 仍出现在传输按钮与设置读取处。
4. 文字摘要：首屏高度预算（封面 258 + 外层 24 + 标题组 + 进度 68 + 传输 68 + dock 58 + 状态 28 + 间距 ≤ 可用高度 700），iPhone 14/15 不滚动、iPhone SE 走 compact 滚动；播放键、快退快进、dock 6 项与状态行行为映射逐条列出。
5. 需要生图/真机才可判的项（实际观感、滚动流畅）由 admin 真机验收。
