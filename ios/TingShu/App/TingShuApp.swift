import SwiftUI

/// RootView 底部 chrome（safeAreaInset 内 VStack 实测高度）。
private struct BottomChromePreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 页面自身系统底部安全区（用于判断 RootView chrome 是否已由系统传入 destination）。
struct PageSafeBottomPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

@main
@MainActor
struct TingShuApp: App {
    @StateObject private var env = AppEnvironment.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(env)
                .environmentObject(env.store)
                .environmentObject(env.player)
                .environmentObject(env.player.clock)
                .environmentObject(env.router)
                .environmentObject(env.toasts)
                .environmentObject(env.covers)
                .environmentObject(env.library)
        }
    }
}

/// 根视图：双 Tab（书架 / 书库）+ NavigationStack（浏览 / 播放器）+ 迷你播放条 + Toast + 退后台落盘。
@MainActor
struct RootView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var router: AppRouter
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("ts_theme") private var themeMode: String = "auto"
    @State private var showRemoveConfirm = false
    @State private var showShelfMerge = false
    @State private var shelfMergePlan: ShelfMergePlan?
    @State private var bottomChromeHeight: CGFloat = 0

    var body: some View {
        let override = colorSchemeOverride
        let effective = override ?? systemScheme
        ZStack(alignment: .bottom) {
            NavigationStack(path: $router.path) {
                TabView(selection: $router.selectedTab) {
                    HomeView()
                        .tabItem { Label("书架", systemImage: "books.vertical.fill") }
                        .tag(0)
                        .toolbar(.hidden, for: .tabBar)
                    LibraryManageView()
                        .tabItem { Label("书库", systemImage: "folder.fill") }
                        .tag(1)
                        .toolbar(.hidden, for: .tabBar)
                }
                .navigationDestination(for: AppRoute.self) { route in
                    switch route {
                    case .browse(let seed):
                        BrowseView(seed: seed).id(seed)
                    case .player:
                        PlayerView()
                    case .bookDetail(let bookId):
                        BookDetailView(bookId: bookId)
                    }
                }
            }
            .tint(Theme.palette(effective).accent)
            .environment(\.bottomChromeHeight, bottomChromeHeight)
            // 多选操作条 → 迷你条 → 自绘悬浮底栏：全部由这一处安全区占位，从下往上叠放不互相遮挡
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if showShelfSelectionBar {
                        shelfSelectionBar(Theme.palette(effective))
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if showMini {
                        MiniPlayerBar()
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if router.path.isEmpty {
                        FloatingTabBar(selection: $router.selectedTab)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: BottomChromePreferenceKey.self, value: geo.size.height)
                    }
                )
                .onPreferenceChange(BottomChromePreferenceKey.self) { height in
                    bottomChromeHeight = height
                }
                .animation(.easeInOut(duration: 0.2), value: showMini)
                .animation(.easeInOut(duration: 0.2), value: router.path.isEmpty)
                .animation(.easeInOut(duration: 0.2), value: showShelfSelectionBar)
            }

            ToastOverlay()
        }
        .preferredColorScheme(override)
        .background(Theme.palette(effective).bg.ignoresSafeArea())
        .sheet(isPresented: $showShelfMerge, onDismiss: { shelfMergePlan = nil }) {
            if let plan = shelfMergePlan {
                FolderMergeSheet(
                    sourceId: plan.sourceId,
                    parentPath: plan.parentPath,
                    parentName: plan.parentName,
                    selections: plan.selections,
                    parentDirId: plan.parentDirId,
                    onMerged: { router.shelfSelection.exit() }
                )
                .environmentObject(env)
                .environmentObject(env.store)
            }
        }
        .alert("移出书架？", isPresented: $showRemoveConfirm) {
            Button("取消", role: .cancel) {}
            Button("移出", role: .destructive) { removeSelectedBooks() }
        } message: {
            Text("将选中的 \(router.shelfSelection.count) 本书移出书架，不改动网盘文件和书库目录。")
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                player.flushProgress()
            }
        }
    }

    private var colorSchemeOverride: ColorScheme? {
        switch themeMode {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    private var showMini: Bool {
        !router.isPlayerOnTop && !player.state.title.isEmpty
    }

    private var showShelfSelectionBar: Bool {
        router.shelfSelection.isSelecting && router.selectedTab == 0 && router.path.isEmpty
    }

    // MARK: - 书架多选操作条（与书架页共用 router.shelfSelection；统一在底部安全区最上层）

    private func shelfSelectionBar(_ p: ThemePalette) -> some View {
        let selection = router.shelfSelection
        return HStack(spacing: 8) {
            Text("已选 \(selection.count) 本")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(p.text2)
            Spacer(minLength: 0)
            shelfSelectionAction("刮削", icon: "sparkles", palette: p, enabled: selection.canScrape, primary: false) {
                scrapeSelected()
            }
            shelfSelectionAction("移出书架", icon: "trash", palette: p, enabled: selection.canRemove, primary: false) {
                showRemoveConfirm = true
            }
            shelfSelectionAction("合并刮削", icon: "rectangle.stack.badge.plus", palette: p, enabled: selection.canMerge, primary: true) {
                beginShelfMerge()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }

    private func shelfSelectionAction(_ title: String, icon: String, palette p: ThemePalette, enabled: Bool, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(primary ? p.onAccent : p.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(primary ? p.accent : p.accentTint))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(title)
    }

    private func scrapeSelected() {
        let books = router.shelfSelection.selectedBooks(in: env.store.books)
        guard !books.isEmpty else { return }
        for book in books {
            env.library.rescrape(bookId: book.id)
        }
        env.toasts.show("正在重新刮削 \(books.count) 本…")
        router.shelfSelection.exit()
    }

    private func removeSelectedBooks() {
        let count = router.shelfSelection.count
        let ids = router.shelfSelection.selectedIds
        guard !ids.isEmpty else { return }
        for id in ids { env.store.removeBook(id: id) }
        env.toasts.show("已移出书架 \(count) 本（不改动网盘文件）")
        router.shelfSelection.exit()
    }

    private func beginShelfMerge() {
        guard let plan = ShelfMergePlan.build(books: env.store.books, selectedIds: router.shelfSelection.selectedIds) else {
            env.toasts.show("请选择同一来源下至少 2 本可合并的书")
            return
        }
        shelfMergePlan = plan
        showShelfMerge = true
    }
}
