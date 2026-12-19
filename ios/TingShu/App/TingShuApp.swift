import SwiftUI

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
            // 迷你条 + 自绘悬浮底栏统一由安全区占位（不再 ZStack 叠放遮挡底部按钮）
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if showMini {
                        MiniPlayerBar()
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if router.path.isEmpty {
                        FloatingTabBar(selection: $router.selectedTab)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: showMini)
                .animation(.easeInOut(duration: 0.2), value: router.path.isEmpty)
            }

            ToastOverlay()
        }
        .preferredColorScheme(override)
        .background(Theme.palette(effective).bg.ignoresSafeArea())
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
}
