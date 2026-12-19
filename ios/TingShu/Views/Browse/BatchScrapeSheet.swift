import SwiftUI

struct ScrapeTarget: Identifiable, Hashable {
    var id: String
    var name: String
    var path: String
}

/// 批量刮削面板：打开先勾选要刮削的目录（默认全选），逐行显示 `搜索中… / ✓ 书名 / 用原名`，
/// 支持「全选 / 清空」与只清选中项再刮（「清空重刮」）。
@MainActor
struct BatchScrapeSheet: View {
    let sourceId: String
    let sourceName: String
    let targets: [ScrapeTarget]
    /// 共同父目录 dirId / 路径（由宿主页传入；仅当合并父目录与宿主目录一致时采用）。
    let parentDirId: String?
    let parentPath: String?

    init(sourceId: String, sourceName: String, targets: [ScrapeTarget], parentDirId: String? = nil, parentPath: String? = nil) {
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.targets = targets
        self.parentDirId = parentDirId
        self.parentPath = parentPath
    }

    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    enum RowState: Equatable {
        case pending
        case scraping
        case ok(String)
        case failed
    }

    @State private var states: [String: RowState] = [:]
    @State private var selectedIds: Set<String> = []
    @State private var didInitSelection = false
    @State private var running = false
    @State private var summary: String?
    @State private var mergeRequest: FolderMergeRequest?
    @State private var didMerge = false

    private var selectedTargets: [ScrapeTarget] {
        targets.filter { selectedIds.contains($0.id) }
    }

    var body: some View {
        let p = Theme.palette(scheme)
        VStack(spacing: 0) {
            header(p)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    if let summary, !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(p.text2)
                            .padding(.bottom, 2)
                    }
                    if targets.isEmpty {
                        Text("这个目录里没有可刮削的专辑")
                            .font(.system(size: 13))
                            .foregroundStyle(p.text2)
                            .padding(.top, 20)
                    } else {
                        ForEach(targets) { target in
                            row(target, p)
                        }
                    }
                }
                .padding(18)
            }
            footer(p)
        }
        .background(p.bg.ignoresSafeArea())
        .onAppear {
            if !didInitSelection {
                didInitSelection = true
                selectedIds = Set(targets.map { $0.id })
            }
        }
        .sheet(item: $mergeRequest, onDismiss: {
            if didMerge { dismiss() }
        }) { request in
            FolderMergeSheet(
                sourceId: request.sourceId,
                parentPath: request.parentPath,
                parentName: request.parentName,
                selections: request.selections,
                parentDirId: request.parentDirId,
                onMerged: { didMerge = true }
            )
            .environmentObject(env)
            .environmentObject(store)
        }
    }

    private func header(_ p: ThemePalette) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("批量刮削")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(p.text)
                Text("\(targets.count) 个目录 · 多源有声书刮削（喜马拉雅 / 猫耳FM / 蜻蜓 FM / 微信读书 / 豆瓣 / Apple 播客 / 百度百科）")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text3)
                HStack(spacing: 8) {
                    Button {
                        selectedIds = Set(targets.map { $0.id })
                    } label: {
                        Text("全选")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(p.accentTint))
                    }
                    .buttonStyle(.plain)
                    .disabled(running || targets.isEmpty || selectedIds.count == targets.count)
                    .opacity(running || targets.isEmpty || selectedIds.count == targets.count ? 0.45 : 1)

                    Button {
                        selectedIds.removeAll()
                    } label: {
                        Text("清空")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.text2)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(p.card))
                            .overlay(Capsule().strokeBorder(p.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(running || selectedIds.isEmpty)
                    .opacity(running || selectedIds.isEmpty ? 0.45 : 1)

                    Text("已选 \(selectedIds.count)/\(targets.count)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.text2)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(p.text2)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(p.card))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 6)
    }

    private func row(_ target: ScrapeTarget, _ p: ThemePalette) -> some View {
        let selected = selectedIds.contains(target.id)
        return HStack(spacing: 10) {
            Button {
                toggleSelection(target.id)
            } label: {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(selected ? p.accent : p.line2)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(running)
            .accessibilityLabel(selected ? "取消选择 \(target.name)" : "选择 \(target.name)")

            VStack(alignment: .leading, spacing: 2) {
                Text(target.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                Text(stateText(target))
                    .font(.system(size: 11.5))
                    .foregroundStyle(stateColor(target, p))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            statusIcon(target, p)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous)
                .fill(selected ? p.accentTint : p.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous)
                .strokeBorder(selected ? p.accent.opacity(0.45) : p.line, lineWidth: 1)
        )
        .opacity(selected || running ? 1 : 0.7)
    }

    private func toggleSelection(_ id: String) {
        guard !running else { return }
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    @ViewBuilder
    private func statusIcon(_ target: ScrapeTarget, _ p: ThemePalette) -> some View {
        switch states[target.id] ?? .pending {
        case .pending:
            Image(systemName: "circle").foregroundStyle(p.line2)
        case .scraping:
            ProgressView().scaleEffect(0.8)
        case .ok:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(p.ok)
        case .failed:
            Image(systemName: "minus.circle").foregroundStyle(p.text3)
        }
    }

    private func stateText(_ target: ScrapeTarget) -> String {
        switch states[target.id] ?? .pending {
        case .pending: return "等待中"
        case .scraping: return "搜索中…"
        case .ok(let title): return "已找到《\(title)》"
        case .failed: return "用原名"
        }
    }

    private func stateColor(_ target: ScrapeTarget, _ p: ThemePalette) -> Color {
        switch states[target.id] ?? .pending {
        case .ok: return p.ok
        case .failed: return p.text3
        default: return p.text2
        }
    }

    private func footer(_ p: ThemePalette) -> some View {
        let count = selectedTargets.count
        let disabled = running || count == 0
        return VStack(spacing: 10) {
            if count >= 2 {
                Button {
                    openFolderMerge()
                } label: {
                    Text("合并为书并刮削 (\(count))")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accentTint))
                        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.accent.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(running)
                .opacity(running ? 0.45 : 1)
            }
            HStack(spacing: 10) {
            Button {
                clearAndRescrape()
            } label: {
                Text("清空重刮 (\(count))")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.text2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .opacity(disabled ? 0.45 : 1)

            Button {
                start()
            } label: {
                Text(running ? "刮削中…" : "开始刮削 (\(count))")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accent))
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .opacity(disabled ? 0.45 : 1)
        }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(p.bg.ignoresSafeArea(edges: .bottom))
    }

    /// 选中的目标目录 → 合并选择项（保持勾选/目标顺序）。
    private var mergeSelections: [FolderMergeSelection] {
        selectedTargets.map { target in
            FolderMergeSelection(dirId: target.id, dirPath: target.path, name: target.name)
        }
    }

    private func openFolderMerge() {
        let selections = mergeSelections
        guard selections.count >= 2 else { return }
        let parent = FolderMergePaths.commonParent(of: selections.map { $0.dirPath })
        let matchedParentDirId: String? = {
            guard let hostPath = parentPath, FolderMergePaths.samePath(parent.path, hostPath) else { return nil }
            return parentDirId
        }()
        didMerge = false
        mergeRequest = FolderMergeRequest(
            sourceId: sourceId,
            parentPath: parent.path,
            parentName: parent.name,
            selections: selections,
            parentDirId: matchedParentDirId
        )
    }

    // MARK: - 刮削流程

    private func start() {
        guard !running else { return }
        let batch = selectedTargets
        guard !batch.isEmpty else { return }
        running = true
        summary = nil
        var initial: [String: RowState] = [:]
        for target in batch { initial[target.id] = .pending }
        states = initial
        Task {
            var okCount = 0
            var failCount = 0
            for target in batch {
                states[target.id] = .scraping
                let outcome = await env.library.scrapeAlbumTarget(
                    sourceId: sourceId,
                    sourceName: sourceName,
                    targetId: target.id,
                    targetName: target.name,
                    targetPath: target.path
                )
                let found = outcome.map { o in
                    !o.coverURL.isEmpty || o.title?.isEmpty == false || o.author?.isEmpty == false
                        || o.narrator?.isEmpty == false || o.desc?.isEmpty == false
                } ?? false
                if !found {
                    failCount += 1
                    states[target.id] = .failed
                } else {
                    okCount += 1
                    let foundTitle: String? = outcome?.title
                    let title = foundTitle?.isEmpty == false ? (foundTitle ?? target.name) : target.name
                    states[target.id] = .ok(title)
                }
            }
            summary = "完成：成功 \(okCount) · 用原名 \(failCount)"
            running = false
        }
    }

    private func clearAndRescrape() {
        guard !running else { return }
        let batch = selectedTargets
        guard !batch.isEmpty else { return }
        for target in batch {
            store.removeAlbumMeta(srcId: sourceId, folderId: target.id)
        }
        start()
    }
}
