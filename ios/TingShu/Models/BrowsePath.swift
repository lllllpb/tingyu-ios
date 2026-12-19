import Foundation

/// 浏览页路径节点（根段=来源名；后续=进入的目录）。
struct BrowseCrumb: Hashable {
    var id: String
    var path: String
    var name: String
}

/// 浏览页顶部 Windows 式分段路径（可点击回溯任一层）纯逻辑。
enum BrowsePath {
    /// 分段列表：空栈时给出来源根段；否则原样返回 stack（首项即来源根）。
    static func segments(rootName: String, stack: [BrowseCrumb]) -> [BrowseCrumb] {
        if stack.isEmpty {
            return [BrowseCrumb(id: "", path: "", name: rootName)]
        }
        var out = stack
        if out[0].name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out[0].name = rootName
        }
        return out
    }

    /// 浏览页初始栈：
    /// - rootless（详情页进入）：只建 seed 这一层，返回即 dismiss() 回详情；seed 为空或指向来源根时回落根段。
    /// - 普通入口：根目录 seed 只建根段，非根目录建 [来源根, seed] 两层。
    static func initialStack(
        rootName: String,
        sourceId: String,
        dirId: String,
        dirPath: String,
        folder: String,
        rootless: Bool
    ) -> [BrowseCrumb] {
        let root = BrowseCrumb(id: "", path: "", name: rootName)
        // 根目录专辑存的是 metaId == src.id / "0" / "/"，不能当 dirId 传给后端
        guard !LibraryScanner.isRootDirId(dirId, sourceId: sourceId) else { return [root] }
        let seedCrumb = BrowseCrumb(
            id: dirId,
            path: dirPath,
            name: folder.isEmpty ? rootName : folder
        )
        return rootless ? [seedCrumb] : [root, seedCrumb]
    }

    /// 点第 index 段：把 stack 截断到 index（越界夹到首/末段）。
    static func truncated(_ stack: [BrowseCrumb], to index: Int) -> [BrowseCrumb] {
        guard !stack.isEmpty else { return [] }
        let clamped = max(0, min(index, stack.count - 1))
        return Array(stack.prefix(clamped + 1))
    }

    /// 是否真的需要切目录（点当前段不触发重载）。
    static func canJump(_ stack: [BrowseCrumb], to index: Int) -> Bool {
        guard !stack.isEmpty else { return false }
        return index >= 0 && index < stack.count - 1
    }
}

/// 底部 chrome 占位补充：RootView 的底部 safeAreaInset 不会传给 navigationDestination 推入的页面，
/// 仅当页面自身系统安全区不足 chrome 高度时补足 chrome 高度；系统已传递足够安全区或 chrome 为 0 时返回 0。
func bottomChromeExtra(chrome: CGFloat, safeBottom: CGFloat) -> CGFloat {
    guard chrome > 0, safeBottom < chrome else { return 0 }
    return chrome
}
