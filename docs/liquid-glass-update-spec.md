# 听屿 v4.1「Liquid Glass」视觉更新实现单

依据：https://liquidglass.onemorethink.dev/docs （Glass 组件规范、layout 页面规则、llms-full.txt 数值）
范围：只做**原生 SwiftUI 视觉层**；不改业务逻辑、数据模型、Info.plist、Bundle ID、最低系统（iOS 16.0）、依赖、`dist/`。
不能用的东西：iOS 26 `.glassEffect()` / SwiftUI Metal shader（CI 为 macos-15 + Xcode 16.4，无新 SDK）；不引第三方包；不使用 WebView。

## 0. 站点口径（提炼，实现照此对齐）

- 玻璃只给**控件与浮层**（底栏、迷你条、Toast、按钮、滑块、胶囊标签、Hero 卡）；列表/面板保持纯色（`BookCard`、章节行、浏览行一律不加材质，避免长列表掉帧）。
- 玻璃四层：`Material` 底 → 染色（clear 用）→ 边缘 rim（浅色无描边/极淡暗线；深色 1px 白 hairline）→ 柔和投影。
- 站点数值：卡片 tint 0.85（浅）/ 0.62（深）、blur≈3、圆角 28；按钮 tint 0.6、高度 32/40/48；按压缩放 swell；Tabs 选中块是透镜（平移 + 轻微放大），支持点击与拖动；Toast 从底部弹起；Badge 22×64（本 App 不做循环流光，不引入）。
- 动效统一 spring：`.spring(response: 0.32, dampingFraction: 0.78)`（切换/弹出）；按压用更紧的 `response: 0.22, dampingFraction: 0.7`；尊重「减弱动态效果」：`@Environment(\.accessibilityReduceMotion)` 时直接跳变。
- 保持「小小书房」松绿/奶油/薄荷色板与图标体系（SF Symbols），只换玻璃质感与层次，不换品牌色。

## 1. 新文件 `ios/TingShu/Views/Theme/LiquidGlass.swift`

设计系统（纯 SwiftUI，无 UIKit 依赖，iOS 16 可用）：

```swift
enum GlassShape { case capsule, circle, rounded(CGFloat) }

extension View {
    /// 站点玻璃表面：ultraThinMaterial + 染色 + rim + 柔和阴影
    func glassSurface(_ shape: GlassShape = .capsule,
                      palette: ThemePalette,
                      scheme: ColorScheme,
                      tint: Double = 0.42,          // clear 玻璃染色强度（0–1）
                      elevation: GlassElevation = .floating) -> some View
}

enum GlassElevation { case none, chrome, floating, card }
struct GlassPressStyle: ButtonStyle { ... }      // scaleEffect(isPressed ? 1.03 : 1) + spring，disabled 不动画
```

实现要点：
- 形状：`.background(.ultraThinMaterial, in: shape)`；上面叠 `shape.fill(tintColor)`：
  - 浅色：`Color.white.opacity(tint)`（0.42 左右的 clear 染色）；深色：`Color(hex: 0x1B261E).opacity(min(1, tint + 0.18))`。
  - `tint == 0` 时不加染色（tinted 玻璃按钮用调用方给的 accent 渐变色）。
- rim：`shape.strokeBorder(rimGradient, lineWidth: 1)`；
  - 浅色：LinearGradient(topLeading `white.opacity(0.75)` → bottomTrailing `palette.line.opacity(0.9)`)，不加深线；
  - 深色：LinearGradient(topLeading `white.opacity(0.30)` → bottomTrailing `white.opacity(0.06)`)，即站点白 hairline。
- 顶部镜面高光：同形状 top→clear 白色渐变描边或叠加（0.6pt，blur 0.4，不改命中区域）。
- 阴影：按 elevation 取 `palette.shadowMini`（chrome，radius 10, y 4）/`palette.shadowSoft`（floating，radius 16, y 8）/`palette.shadowBook`（card，radius 22, y 10）/无（none）。阴影只加在形状外层，不重复叠加。
- 必须保留原有点击区域（`contentShape`），除明确写出外不改变任何布局尺寸。
- `GlassPressStyle`：`configuration.label.scaleEffect(isPressed ? 1.03 : 1).animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.7), value: isPressed)`；`@Environment(\.isEnabled)` 为 false 时不动画。

## 2. 背景要「有东西可弯」：`Theme.swift`

`Theme.pageBackground(_:)` 改为：原线性渐变保留 + 2 个静态大号 `RadialGradient` 色块（不做动画）：
- 浅色：`palette.accent.opacity(0.10)`（topTrailing 附近）+ `Color(hex: 0xF3E7D3).opacity(0.55)`（midLeading）；
- 深色：`palette.accent.opacity(0.12)` + `Color(hex: 0x1E2A22).opacity(0.6)`。
- 实现为 `ZStack { 原渐变; blobs }`，不改变现有调用签名与 `.ignoresSafeArea()` 用法。

## 3. 落点清单（按文件）

### A. `Views/Components/FloatingTabBar.swift`（透镜 tab）
- 外壳：`glassSurface(.capsule, palette:, scheme:, tint: 0.38, elevation: .floating)`，保留 `.padding(.horizontal, 30)` / `.padding(.bottom, 6)` 与 `padding(.vertical, 11)`。
- 选中块：仍是 `Capsule()` + `matchedGeometryEffect(id: "tab-highlight", in:)`，改为玻璃块（`.ultraThinMaterial` + 深浅 rim）+ `.shadow(color: p.shadowSoft, radius: 6, y: 3)`；切换动画 `.spring(response: 0.34, dampingFraction: 0.82)`。
- 透镜感：选中项图标/文字 `scaleEffect(isSelected ? 1.06 : 1)`；选中色 `p.text`。
- 新增横向拖动（`DragGesture(minimumDistance: 0)` 只加在 tab bar 本身）：按 x 换算 0/1，跨中线切换并 `UISelectionFeedbackGenerator().selectionChanged()`；不改 `safeAreaInset` 高度。
- 保留 `accessibilityLabel` 与 `.isSelected` traits。

### B. `Views/Player/MiniPlayerBar.swift`
- 外壳：`glassSurface(.capsule, palette:, scheme:, tint: 0.42, elevation: .floating)` 替换 `.background(.ultraThinMaterial, in: Capsule())` + `.overlay(strokeBorder p.line)`；保留 `clipShape(Capsule())`、padding 与约 73pt 高度。
- 播放键：`accent` tinted 玻璃圆（accent 渐变填充 + 轻 rim 高光），直径 36 不变。
- 迷你按钮/封面点击区加 `.buttonStyle(GlassPressStyle(...))`，不改 layout。
- 进度条：保持 2pt，填充改 `LinearGradient(accent → accent.opacity(0.7))`。

### C. `Views/Components/ToastOverlay.swift`
- 胶囊外壳改 `glassSurface(.capsule, palette:, scheme:, tint: 0.55, elevation: .floating)`，文字 `p.text`；不再用 `p.text.opacity(0.92)` 实心块。
- 入场/退场：`.transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))` + `.animation(.spring(response: 0.36, dampingFraction: 0.8), value: toasts.message)`；`.padding(.bottom, 104)` 不变。

### D. `Views/Player/PlayerView.swift`
- `roundButton` / `controlButton` / `SleepButtonView` 圆钮：`glassSurface(.circle, …, tint: 0.35, elevation: .chrome)`；尺寸 38 与原 control 尺寸不变。
- `playButton`：accent-tinted 玻璃大圆（accent 渐变 + rim 高光 + shadowBook），外径不动；按下走 `GlassPressStyle`。
- `controlsSection` 倍速胶囊、`PlayerExtraRow` 书签/睡眠胶囊：`glassSurface(.capsule, tint: 0.35)`；「延长 10 分钟」保持 accent 实心主按钮。
- `artSection`：外层 `RoundedRectangle(cornerRadius: 28)` 卡片改 `glassSurface(.rounded(28), tint: 0.30, elevation: .card)`；封面 20 圆角、272 宽、padding 14 不动。
- `PlayerProgressView`：轨道保持 4pt；滑块改小玻璃透镜（静止 12pt，拖动 16pt 用 `scaleEffect`），填充/缓冲宽度逻辑不动。
- `PlayerSheets`：只把各 Sheet 顶部关闭按钮（实心 card 圆）统一为玻璃圆；Sheet 背景/列表保持原样。

### E. `Views/Home/HomeView.swift`
- `ContinueHero`：`RoundedRectangle(Theme.rMd)` 背景+描边替换为 `glassSurface(.rounded(Theme.rMd), tint: 0.45, elevation: .card)`；文案/尺寸不变。
- `header` 的 `iconButton`：玻璃圆（`glassSurface(.circle, tint: 0.3, elevation: .chrome)`），38pt 不变。
- `searchBar`：玻璃胶囊（`glassSurface(.capsule, tint: 0.35, elevation: .chrome)`）。
- **`BookCard` 不加任何材质/玻璃**（3 列长网格性能红线）；`progressCard`、`shelfPlank`、空态保持原样。

### F. `App/TingShuApp.swift` 的 `shelfSelectionBar`
- 背景替换为 `glassSurface(.rounded(Theme.rSm), tint: 0.45, elevation: .floating)`；主按钮保留 accent 实心胶囊，高度不变（`BottomChromePreferenceKey` 依赖实测）。

### G. `Views/Browse/BrowseView.swift` 的 `mergeBar`
- 同 F：`glassSurface(.rounded(Theme.rSm), tint: 0.45, elevation: .floating)`；间距/padding/按钮不改。

### H. `Views/Library/BookDetailView.swift`
- `topBar` 圆形按钮玻璃化；`BookPrimaryPlayButton` 改 accent-tinted 玻璃胶囊（accent 渐变 + rim + 阴影），尺寸/文案/点击不变；不改章节行、列表容器与 `focusResumeOnOpen` 逻辑。

### I. `Views/Library/LibraryManageView.swift`
- `header` 圆形按钮玻璃化；`toolButton` 改玻璃胶囊（保持 ≥44pt 点击区）；`SourceRow`/`rootRow` 等列表行保持纯色不加材质。

## 4. 红线
- 不动 `Info.plist`、`dist/`、`project.yml` 的 Bundle ID / 版本 / 部署目标 / 权限 / UIBackgroundModes。
- 不引入 `.glassEffect`、Metal shader、第三方包、WebView。
- 不在 `LazyVStack` / `LazyVGrid` 行内加 `Material` 或 `glassSurface`。
- 不改 `BottomChromePreferenceKey` / `PageSafeBottomPreferenceKey` 测量语义与既有底部间距补偿（合并条/详情底部仍只等于迷你条高度）。
- 不碰播放、解析、缓存、刮削、队列、存储逻辑；`CoreLogicTests` 129 项必须仍全过。
- 保留所有原有 `accessibilityLabel`；图标按钮不改成纯文字。

## 5. 自检
1. `/opt/data/tools/swift` 的 `swiftc -parse` 扫全部 `ios/TingShu` swift 文件 rc=0；
2. Linux 可跑测试 129 项 0 失败；
3. `git diff --check` rc=0；
4. grep 确认 `BookCard` / `ChapterRowView` / 浏览行内无新增 `glassSurface` / `Material`；
5. 报告改动文件清单与每处落点，不 commit / 不 push。
