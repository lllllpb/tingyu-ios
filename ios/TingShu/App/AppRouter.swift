import Foundation
import SwiftUI
import Combine

/// RootView 底部 chrome（多选条 / 迷你播放条 / 悬浮底栏）实测高度。
/// NavigationStack 的 safeAreaInset 不会传给 navigationDestination 推入的页面，子页通过该环境值补足底部间距。
private struct BottomChromeHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var bottomChromeHeight: CGFloat {
        get { self[BottomChromeHeightKey.self] }
        set { self[BottomChromeHeightKey.self] = newValue }
    }
}

/// 浏览页入口（首页书架 / 来源列表 / 继续收听 跳转用）。
struct BrowseSeed: Hashable {
    var srcId: String
    var dirId: String
    var dirPath: String
    var folder: String
    /// 从详情页进入：面包屑栈只建 seed 这一层，返回即回详情页，不再先弹到来源根。
    var rootless: Bool = false

    static func root(_ source: Source) -> BrowseSeed {
        BrowseSeed(srcId: source.id, dirId: "", dirPath: "", folder: source.name)
    }
}

enum AppRoute: Hashable {
    case browse(BrowseSeed)
    case player
    case bookDetail(bookId: String)
}

/// 三屏导航栈：首页 → 浏览 → 播放器（对应原 app.js 的 navBack 分层返回）。
@MainActor
final class AppRouter: ObservableObject {
    @Published var path: [AppRoute] = []
    /// 底部 Tab：0 = 书架，1 = 书库
    @Published var selectedTab: Int = 0
    /// 书架多选状态：书架页与 RootView 底部操作条共用（底部条统一由 RootView 承载，避免嵌套 safeAreaInset 互相遮挡）。
    @Published var shelfSelection = ShelfSelectionState()

    var isPlayerOnTop: Bool { path.last == .player }

    func openShelfTab() { selectedTab = 0 }
    func openLibraryTab() { selectedTab = 1 }

    var topBrowseSeed: BrowseSeed? {
        for route in path.reversed() {
            if case .browse(let seed) = route { return seed }
        }
        return nil
    }

    func openBrowse(_ seed: BrowseSeed) {
        if case .browse = path.last {
            path[path.count - 1] = .browse(seed)
        } else {
            path.append(.browse(seed))
        }
    }

    func openPlayer() {
        if path.last != .player { path.append(.player) }
    }

    /// 书架「播放全部」等入口：直接落到浏览页 + 播放器两层。
    func openBrowseAndPlayer(_ seed: BrowseSeed) {
        path = [.browse(seed), .player]
    }

    /// 阶段 C：从书架进入书籍详情页（已是同一本就复用栈顶）。
    func openBookDetail(_ bookId: String) {
        if case .bookDetail(let current) = path.last, current == bookId { return }
        if case .bookDetail = path.last {
            path[path.count - 1] = .bookDetail(bookId: bookId)
        } else {
            path.append(.bookDetail(bookId: bookId))
        }
    }

    /// 从播放器回到它下面的页面（浏览页或首页）。
    func closePlayer() {
        if path.last == .player { path.removeLast() }
    }

    /// 返回首页（关闭所有页面）。
    func popToRoot() { path.removeAll() }

    /// 阶段 C：退出播放直回主书架（关闭浏览/播放栈并切到书架 Tab）。
    func exitPlayerToShelf() {
        popToRoot()
        openShelfTab()
    }
}
