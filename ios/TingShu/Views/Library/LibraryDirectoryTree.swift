import SwiftUI

/// 书库目录树触发的合并请求（复用 `FolderMergeSheet` / `LibraryService.mergeFolders`）。
struct FolderMergeRequest: Identifiable {
    let id = UUID()
    let sourceId: String
    let parentPath: String
    let parentName: String
    let selections: [FolderMergeSelection]
    let parentDirId: String?

    init(sourceId: String, parentPath: String, parentName: String, selections: [FolderMergeSelection], parentDirId: String? = nil) {
        self.sourceId = sourceId
        self.parentPath = parentPath
        self.parentName = parentName
        self.selections = selections
        self.parentDirId = parentDirId
    }
}

/// 资源库目录树状态：按节点（来源 → 书库根 → 目录/卷）懒加载子目录 + 多选合并。
@MainActor
final class LibraryTreeModel: ObservableObject {
    @Published var expanded: Set<String> = []
    @Published var children: [String: [MediaItem]] = [:]
    /// 每个节点目录的直接音频数（用于区分「空目录」和「无子目录但含音频」）。
    @Published var audioCounts: [String: Int] = [:]
    @Published var loading: Set<String> = []
    @Published var errors: [String: String] = [:]
    @Published var selecting = false
    @Published var selection: [FolderMergeSelection] = []
    @Published var selectionSourceId: String?
    /// 每个选中目录的父目录 dirId（按 dirPath 记录；合并时若一致则作为 parentDirId 落盘）。
    @Published var selectionParentDirIds: [String: String] = [:]
    @Published var pendingMerge: FolderMergeRequest?

    static func nodeKey(sourceId: String, dirId: String) -> String {
        "\(sourceId)|\(dirId)"
    }

    static func sourceKey(_ sourceId: String) -> String {
        "src|\(sourceId)"
    }

    static func rootKey(sourceId: String, rootId: String) -> String {
        "root|\(sourceId)|\(rootId)"
    }

    func isExpanded(_ key: String) -> Bool { expanded.contains(key) }

    func toggleSource(_ sourceId: String) {
        let key = Self.sourceKey(sourceId)
        if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
    }

    func toggleRoot(source: Source, root: LibraryRoot, resolver: MediaResolver, log: DiagnosticLog? = nil) {
        let key = Self.rootKey(sourceId: source.id, rootId: root.id)
        if expanded.contains(key) {
            expanded.remove(key)
            return
        }
        expanded.insert(key)
        let dirId = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(root.dirId, sourceId: source.id))
        loadChildren(source: source, dirId: dirId, resolver: resolver, log: log)
    }

    func toggleDir(source: Source, dirId: String, resolver: MediaResolver, log: DiagnosticLog? = nil) {
        let key = Self.nodeKey(sourceId: source.id, dirId: dirId)
        if expanded.contains(key) {
            expanded.remove(key)
            return
        }
        expanded.insert(key)
        loadChildren(source: source, dirId: dirId, resolver: resolver, log: log)
    }

    /// 展开时懒加载子目录（只取目录；音频不出现在树里，但记录数量用于空目录提示）。
    func loadChildren(source: Source, dirId: String, resolver: MediaResolver, force: Bool = false, log: DiagnosticLog? = nil) {
        let key = Self.nodeKey(sourceId: source.id, dirId: dirId)
        if !force, children[key] != nil { return }
        if loading.contains(key) { return }
        loading.insert(key)
        errors[key] = nil
        Task { [weak self] in
            do {
                let result = try await resolver.listAll(source: source, dirId: dirId)
                let dirs = MediaSorter.browseSort(result.items.filter { $0.dir })
                let audio = LibraryTreeSummary.audioCount(in: result.items)
                self?.children[key] = dirs
                self?.audioCounts[key] = audio
                log?.append("tree.load dir=\(dirId) dirs=\(dirs.count) audio=\(audio)")
            } catch {
                self?.errors[key] = error.localizedDescription
            }
            self?.loading.remove(key)
        }
    }

    func toggleSelectionMode() {
        selecting.toggle()
        if !selecting { clearSelection() }
    }

    func clearSelection() {
        selection.removeAll()
        selectionSourceId = nil
        selectionParentDirIds.removeAll()
    }

    /// 加入/移出合并选择；`false` 表示跨来源被拒（由视图提示）。
    @discardableResult
    func toggleSelection(sourceId: String, item: MediaItem, parentPath: String, parentDirId: String? = nil) -> Bool {
        if let current = selectionSourceId, current != sourceId { return false }
        let dirPath = item.path.isEmpty
            ? LibraryScanner.childDirPath(parent: parentPath, childName: item.name)
            : item.path
        if let idx = selection.firstIndex(where: { $0.dirPath == dirPath }) {
            selection.remove(at: idx)
            selectionParentDirIds.removeValue(forKey: dirPath)
            if selection.isEmpty {
                selectionSourceId = nil
                selectionParentDirIds.removeAll()
            }
            return true
        }
        selectionSourceId = sourceId
        if let parentDirId { selectionParentDirIds[dirPath] = parentDirId }
        selection.append(FolderMergeSelection(dirId: LibraryScanner.childDirId(item), dirPath: dirPath, name: item.name))
        return true
    }

    func isSelected(item: MediaItem, parentPath: String) -> Bool {
        let dirPath = item.path.isEmpty
            ? LibraryScanner.childDirPath(parent: parentPath, childName: item.name)
            : item.path
        return selection.contains { $0.dirPath == dirPath }
    }

    func prepareMerge() {
        guard let sourceId = selectionSourceId, selection.count >= 2 else { return }
        let parent = FolderMergePaths.commonParent(of: selection.map { $0.dirPath })
        let parentIds = selection.compactMap { selectionParentDirIds[$0.dirPath] }
        let commonParentDirId: String? = {
            guard parentIds.count == selection.count, let first = parentIds.first,
                  parentIds.allSatisfy({ $0 == first }) else { return nil }
            return first
        }()
        pendingMerge = FolderMergeRequest(
            sourceId: sourceId,
            parentPath: parent.path,
            parentName: parent.name,
            selections: selection,
            parentDirId: commonParentDirId
        )
    }
}

/// 书库 Tab 的「目录树」区块：来源 → 书库根 → 书/卷，展开懒加载子目录；右上角「多选合并」勾选目录后改名合并入库。
@MainActor
struct LibraryDirectoryTree: View {
    @ObservedObject var tree: LibraryTreeModel
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var library: LibraryService
    @Environment(\.colorScheme) private var scheme

    private struct Row: Identifiable {
        enum Kind {
            case source(Source)
            case root(Source, LibraryRoot)
            case dir(Source, MediaItem, dirPath: String, parentPath: String, parentDirId: String)
            case hint(String)
            case error(String)
        }
        let id: String
        let depth: Int
        let kind: Kind
    }

    var body: some View {
        let p = Theme.palette(scheme)
        let rows = buildRows()
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("目录树")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.4)
                    .foregroundStyle(p.text3)
                Spacer()
                Button {
                    tree.toggleSelectionMode()
                } label: {
                    Label(tree.selecting ? "完成" : "多选合并", systemImage: tree.selecting ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.accent)
                }
                .buttonStyle(.plain)
                .disabled(store.sources.isEmpty)
            }
            if store.sources.isEmpty {
                Text("还没有来源；添加来源并绑定书库目录后，这里会按「来源 → 书库根 → 目录/卷」显示。")
                    .font(.system(size: 12))
                    .foregroundStyle(p.text2)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            Divider().overlay(p.line).padding(.leading, CGFloat(18 + row.depth * 18))
                        }
                        rowView(row, p)
                    }
                }
                .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))

                if tree.selecting {
                    mergeBar(p)
                }
            }
        }
        .sheet(item: $tree.pendingMerge, onDismiss: {
            tree.clearSelection()
            tree.selecting = false
        }) { request in
            FolderMergeSheet(
                sourceId: request.sourceId,
                parentPath: request.parentPath,
                parentName: request.parentName,
                selections: request.selections,
                parentDirId: request.parentDirId
            )
            .environmentObject(env)
            .environmentObject(store)
        }
    }

    // MARK: - 行构建（扁平化避免递归视图类型）

    private func buildRows() -> [Row] {
        var out: [Row] = []
        for source in store.sources {
            out.append(Row(id: "s|\(source.id)", depth: 0, kind: .source(source)))
            guard tree.isExpanded(LibraryTreeModel.sourceKey(source.id)) else { continue }
            let roots = store.libraryRoots.filter { $0.sourceId == source.id }
            if roots.isEmpty {
                out.append(Row(id: "h|\(source.id)|roots", depth: 1, kind: .hint("未绑定书库目录（可在网盘浏览页设为书库目录）")))
                continue
            }
            for root in roots {
                out.append(Row(id: "r|\(source.id)|\(root.id)", depth: 1, kind: .root(source, root)))
                guard tree.isExpanded(LibraryTreeModel.rootKey(sourceId: source.id, rootId: root.id)) else { continue }
                let dirId = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(root.dirId, sourceId: source.id))
                appendChildren(source: source, dirId: dirId, parentPath: root.dirPath, depth: 2, into: &out)
            }
        }
        return out
    }

    private func appendChildren(source: Source, dirId: String, parentPath: String, depth: Int, into out: inout [Row]) {
        let key = LibraryTreeModel.nodeKey(sourceId: source.id, dirId: dirId)
        if tree.loading.contains(key) {
            out.append(Row(id: "load|\(key)", depth: depth, kind: .hint("正在读取目录…")))
            return
        }
        if let error = tree.errors[key] {
            out.append(Row(id: "err|\(key)", depth: depth, kind: .error(error)))
            return
        }
        let dirs = tree.children[key] ?? []
        if dirs.isEmpty {
            out.append(Row(id: "empty|\(key)", depth: depth, kind: .hint(LibraryTreeSummary.emptyHint(audioCount: tree.audioCounts[key] ?? 0))))
            return
        }
        let rowParentDirId = LibraryScanner.isRootDirId(dirId, sourceId: source.id) ? source.id : dirId
        for item in dirs {
            let childId = LibraryScanner.childDirId(item)
            let childPath = item.path.isEmpty
                ? LibraryScanner.childDirPath(parent: parentPath, childName: item.name)
                : item.path
            let rowId = "d|\(source.id)|\(childPath)"
            out.append(Row(id: rowId, depth: depth, kind: .dir(source, item, dirPath: childPath, parentPath: parentPath, parentDirId: rowParentDirId)))
            if tree.isExpanded(LibraryTreeModel.nodeKey(sourceId: source.id, dirId: childId)) {
                appendChildren(source: source, dirId: childId, parentPath: childPath, depth: depth + 1, into: &out)
            }
        }
    }

    // MARK: - 行视图

    @ViewBuilder
    private func rowView(_ row: Row, _ p: ThemePalette) -> some View {
        switch row.kind {
        case .source(let source):
            let open = tree.isExpanded(LibraryTreeModel.sourceKey(source.id))
            Button {
                tree.toggleSource(source.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(p.text3)
                        .frame(width: 14)
                    Image(systemName: sourceIcon(source))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.accent)
                    Text(source.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(store.books.filter { $0.sourceId == source.id }.count) 本")
                        .font(.system(size: 11))
                        .foregroundStyle(p.text3)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

        case .root(let source, let root):
            let open = tree.isExpanded(LibraryTreeModel.rootKey(sourceId: source.id, rootId: root.id))
            Button {
                tree.toggleRoot(source: source, root: root, resolver: env.resolver, log: env.log)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(p.text3)
                        .frame(width: 14)
                    Image(systemName: "books.vertical.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(root.displayName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(p.text)
                            .lineLimit(1)
                        Text("书库根 · \(root.dirPath.isEmpty ? "来源根目录" : root.dirPath)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(p.text3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text("\(store.books.filter { $0.rootId == root.id }.count) 本")
                        .font(.system(size: 11))
                        .foregroundStyle(p.text3)
                }
                .padding(.leading, CGFloat(12 + row.depth * 18))
                .padding(.trailing, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

        case .dir(let source, let item, dirPath: let dirPath, parentPath: let parentPath, parentDirId: let parentDirId):
            dirRow(source: source, item: item, dirPath: dirPath, parentPath: parentPath, parentDirId: parentDirId, depth: row.depth, p: p)

        case .hint(let text):
            HStack(spacing: 6) {
                Text(text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text3)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(12 + row.depth * 18))
            .padding(.trailing, 12)
            .padding(.vertical, 8)

        case .error(let text):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(p.err)
                Text("读取失败：\(text)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.err)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(12 + row.depth * 18))
            .padding(.trailing, 12)
            .padding(.vertical, 8)
        }
    }

    private func dirRow(source: Source, item: MediaItem, dirPath: String, parentPath: String, parentDirId: String, depth: Int, p: ThemePalette) -> some View {
        let dirId = LibraryScanner.childDirId(item)
        let key = LibraryTreeModel.nodeKey(sourceId: source.id, dirId: dirId)
        let open = tree.isExpanded(key)
        let selected = tree.selecting && tree.isSelected(item: item, parentPath: parentPath)
        let badge = badgeText(sourceId: source.id, item: item)
        return HStack(spacing: 6) {
            Button {
                tree.toggleDir(source: source, dirId: dirId, resolver: env.resolver, log: env.log)
            } label: {
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(p.text3)
                    .frame(width: 24, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(open ? "折叠" : "展开") \(item.name)")

            Button {
                if tree.selecting {
                    if !tree.toggleSelection(sourceId: source.id, item: item, parentPath: parentPath, parentDirId: parentDirId) {
                        env.toasts.show("一次只能合并同一来源下的目录")
                    }
                } else {
                    tree.toggleDir(source: source, dirId: dirId, resolver: env.resolver, log: env.log)
                }
            } label: {
                HStack(spacing: 8) {
                    if tree.selecting {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(selected ? p.accent : p.line2)
                    }
                    Image(systemName: "folder.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(selected ? p.accent : p.accent.opacity(0.85))
                    Text(item.name)
                        .font(.system(size: 13))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(badge == "卷" ? p.text3 : p.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(badge == "卷" ? p.card2 : p.accentTint))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.name)
        }
        .padding(.leading, CGFloat(8 + depth * 18))
        .padding(.trailing, 12)
        .background(selected ? p.accentTint.opacity(0.5) : Color.clear)
    }

    private func mergeBar(_ p: ThemePalette) -> some View {
        let disabled = tree.selection.count < 2 || library.isBusy
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("已选 \(tree.selection.count) 个目录")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.text)
                Text("在目录树里勾选子目录（如各季/各卷），合并成一本并起名刮削")
                    .font(.system(size: 10.5))
                    .foregroundStyle(p.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                tree.prepareMerge()
            } label: {
                Label("合并为书", systemImage: "rectangle.stack.badge.plus")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(p.accent))
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .opacity(disabled ? 0.45 : 1)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
    }

    // MARK: - 标签

    private func sourceIcon(_ source: Source) -> String {
        switch source.type {
        case .quark: return "cloud.fill"
        case .webdav: return "server.rack"
        case .local: return "folder.fill"
        }
    }

    private func badgeText(sourceId: String, item: MediaItem) -> String? {
        let raw = LibraryScanner.childDirId(item)
        let normalized = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(raw, sourceId: sourceId))
        if let book = store.book(id: Book.makeId(sourceId: sourceId, dirId: normalized)) ?? store.book(id: Book.makeId(sourceId: sourceId, dirId: raw)) {
            if let volumes = book.volumeDirs, !volumes.isEmpty {
                return "书 · \(volumes.count) 卷"
            }
            return "书 · \(book.trackCount) 集"
        }
        let isVolume = store.books.contains { book in
            guard book.sourceId == sourceId, let volumes = book.volumeDirs else { return false }
            return volumes.contains { $0.dirId == raw || $0.dirId == normalized }
        }
        return isVolume ? "卷" : nil
    }
}
