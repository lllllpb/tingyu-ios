import SwiftUI

/// Tab 2「书库」：上半区管理 LibraryRoot（单目录/全量扫描 + 进度条 + 取消 + 删除），
/// 下半区承接原来源管理（夸克 / WebDAV / 本地文件夹增改删测活），并保留备份导出/导入与诊断日志入口。
@MainActor
struct LibraryManageView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var library: LibraryService
    @Environment(\.colorScheme) private var scheme

    @State private var showAddSource = false
    @State private var editSource: Source?
    @State private var showBackup = false
    @State private var showDiagnostics = false
    @State private var pendingDeleteRoot: LibraryRoot?
    @StateObject private var tree = LibraryTreeModel()

    var body: some View {
        let p = Theme.palette(scheme)
        ZStack {
            Theme.pageBackground(p).ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    header(p)
                    if library.scanning || library.scraping {
                        progressCard(p)
                    }
                    rootsSection(p)
                    LibraryDirectoryTree(tree: tree)
                    sourcesSection(p)
                    toolsSection(p)
                    Text("书库目录自动递归找书：目录内直接含音频即收拢为 1 本；目录树或浏览页「多选合并」可把几个子目录（各季/各卷）合成一本并起名刮削，书籍详情可手动刮削 / 拆分合并")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.text3)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showAddSource) {
            SourceEditorSheet(editing: nil) { saved in
                router.openBrowse(BrowseSeed.root(saved))
            }
            .environmentObject(env)
            .environmentObject(store)
            .environmentObject(player)
        }
        .sheet(item: $editSource) { source in
            SourceEditorSheet(editing: source) { _ in }
                .environmentObject(env)
                .environmentObject(store)
                .environmentObject(player)
        }
        .sheet(isPresented: $showBackup) {
            BackupSheet()
                .environmentObject(env)
                .environmentObject(store)
        }
        .sheet(isPresented: $showDiagnostics) {
            DiagnosticsSheet()
                .environmentObject(env)
                .environmentObject(player)
                .environmentObject(store)
        }
        .alert("删除书库目录？", isPresented: Binding(
            get: { pendingDeleteRoot != nil },
            set: { if !$0 { pendingDeleteRoot = nil } }
        )) {
            Button("取消", role: .cancel) { pendingDeleteRoot = nil }
            Button("删除", role: .destructive) {
                if let root = pendingDeleteRoot {
                    store.removeLibraryRoot(id: root.id)
                    env.toasts.show("已删除书库目录「\(root.displayName)」（不改动网盘文件）")
                }
                pendingDeleteRoot = nil
            }
        } message: {
            if let root = pendingDeleteRoot {
                Text("会同时从书架移除「\(root.displayName)」下的书，不改动网盘文件。")
            }
        }
    }

    // MARK: - 顶部

    private func header(_ p: ThemePalette) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("LIBRARY")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.7)
                    .foregroundStyle(p.text3)
                Text("书库")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(p.text)
                Text("\(store.libraryRoots.count) 个书库目录 · \(store.sources.count) 个来源")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text3)
            }
            Spacer(minLength: 0)
            Button {
                showAddSource = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.text)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(p.card))
                    .overlay(Circle().strokeBorder(p.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("添加来源")
        }
        .padding(.top, 4)
    }

    private func progressCard(_ p: ThemePalette) -> some View {
        let activeName = library.activeRootId.flatMap { store.libraryRoot(id: $0)?.displayName } ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.8)
                Text(library.scanning ? "扫描中\(activeName.isEmpty ? "" : " · \(activeName)")" : "正在刮削")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button("取消") {
                    env.library.cancel()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(p.err)
                .buttonStyle(.plain)
            }
            if library.scanning, let p0 = library.progress {
                Text("已扫 \(p0.scannedDirs) 个目录 · 发现 \(p0.foundBooks) 本")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text2)
                Text(p0.currentPath.isEmpty ? "准备扫描…" : p0.currentPath)
                    .font(.system(size: 11))
                    .foregroundStyle(p.text3)
                    .lineLimit(1)
            }
            if library.scraping && library.scrapeTotal > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(p.line).frame(height: 3)
                        Capsule().fill(p.accent)
                            .frame(width: geo.size.width * CGFloat(min(1, Double(library.scrapeDone) / Double(max(1, library.scrapeTotal)))), height: 3)
                    }
                }
                .frame(height: 3)
                Text("刮削 \(library.scrapeDone)/\(library.scrapeTotal) · \(library.scrapeCurrent)")
                    .font(.system(size: 11))
                    .foregroundStyle(p.text3)
                    .lineLimit(1)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
    }

    // MARK: - 书库目录

    private func rootsSection(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("书库目录")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.4)
                    .foregroundStyle(p.text3)
                Spacer()
                Button {
                    env.library.scanAll()
                } label: {
                    Label("扫描全部", systemImage: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.accent)
                }
                .buttonStyle(.plain)
                .disabled(store.libraryRoots.isEmpty || library.isBusy)
                .opacity(store.libraryRoots.isEmpty || library.isBusy ? 0.4 : 1)
            }
            if store.libraryRoots.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("还没有绑定书库目录")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.text)
                    Text("在下方来源中进入任意目录，点右上角「设为书库目录」；扫描后目录内直接含音频的叶子目录会收拢成 1 本书。")
                        .font(.system(size: 12))
                        .foregroundStyle(p.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            } else {
                VStack(spacing: 0) {
                    ForEach(store.libraryRoots) { root in
                        rootRow(root, p)
                        if root.id != store.libraryRoots.last?.id {
                            Divider().overlay(p.line).padding(.leading, 54)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            }
        }
    }

    private func rootRow(_ root: LibraryRoot, _ p: ThemePalette) -> some View {
        let bookCount = store.books.filter { $0.rootId == root.id }.count
        let sourceName = store.source(id: root.sourceId)?.name ?? "来源已删除"
        return HStack(spacing: 12) {
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(p.accent)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(p.accentTint))
            VStack(alignment: .leading, spacing: 2) {
                Text(root.displayName)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                Text("\(sourceName) · \(root.dirPath.isEmpty ? "来源根目录" : root.dirPath)")
                    .font(.system(size: 11))
                    .foregroundStyle(p.text3)
                    .lineLimit(1)
                Text("\(bookCount) 本 · 上次扫描 \(lastScanText(root.lastScannedAt))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(p.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                env.library.scan(root: root)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(library.isBusy ? p.text3 : p.accent)
                    .frame(width: 32, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(library.isBusy)
            .accessibilityLabel("扫描 \(root.displayName)")
            Button {
                pendingDeleteRoot = root
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.text3)
                    .frame(width: 32, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除书库目录 \(root.displayName)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func lastScanText(_ ms: Double) -> String {
        if ms <= 0 { return "未扫描" }
        let date = Date(timeIntervalSince1970: ms / 1000)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    // MARK: - 我的来源

    private func sourcesSection(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("我的来源")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.4)
                    .foregroundStyle(p.text3)
                Spacer()
                Button {
                    showAddSource = true
                } label: {
                    Label("添加来源", systemImage: "plus.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.accent)
                }
                .buttonStyle(.plain)
            }
            if store.sources.isEmpty {
                Button {
                    showAddSource = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(p.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("添加第一个来源")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(p.text)
                            Text("夸克网盘 Cookie / WebDAV / 本地文件夹")
                                .font(.system(size: 12))
                                .foregroundStyle(p.text2)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: 0) {
                    ForEach(store.sources) { source in
                        SourceRow(
                            source: source,
                            palette: p,
                            onOpen: { router.openBrowse(BrowseSeed.root(source)) },
                            onEdit: { editSource = source },
                            onDelete: { deleteSource(source) }
                        )
                        if source.id != store.sources.last?.id {
                            Divider().overlay(p.line).padding(.leading, 54)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            }
        }
    }

    private func deleteSource(_ source: Source) {
        let isPlayingThis = player.currentSource?.id == source.id && (player.state.ready || player.state.playing || player.state.prep)
        if source.type == .local && isPlayingThis {
            env.toasts.show("正在播放这个本地来源，先停掉或切换到别的来源再删除")
            return
        }
        if player.currentSource?.id == source.id {
            player.stop()
        }
        store.removeSource(id: source.id)
        env.toasts.show("已删除来源「\(source.name)」")
    }

    // MARK: - 工具

    private func toolsSection(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("工具")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(p.text3)
            HStack(spacing: 10) {
                toolButton("备份与恢复", systemImage: "square.and.arrow.up", palette: p) {
                    showBackup = true
                }
                toolButton("诊断日志", systemImage: "doc.text.magnifyingglass", palette: p) {
                    showDiagnostics = true
                }
            }
        }
    }

    private func toolButton(_ title: String, systemImage: String, palette p: ThemePalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(p.text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 来源行

@MainActor
private struct SourceRow: View {
    let source: Source
    let palette: ThemePalette
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    Image(systemName: iconName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 34, height: 34)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.accentTint))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                        Text(detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.text3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                Button {
                    onEdit()
                } label: {
                    Label("编辑来源", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("删除来源", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.text3)
                    .frame(width: 34, height: 40)
                    .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var iconName: String {
        switch source.type {
        case .quark: return "cloud.fill"
        case .webdav: return "server.rack"
        case .local: return "folder.fill"
        }
    }

    private var detail: String {
        switch source.type {
        case .quark:
            return "夸克网盘 · Cookie \(source.cookie?.isEmpty == false ? "已配置" : "未配置")"
        case .webdav:
            let base = Source.normalizeWebDAVBase(source.base ?? "")
            return base.isEmpty ? "WebDAV" : base
        case .local:
            return "本地文件夹 · 书签已授权"
        }
    }
}
