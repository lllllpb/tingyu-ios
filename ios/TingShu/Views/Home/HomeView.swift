import SwiftUI

fileprivate struct ContinueInfo {
    var srcId: String
    var folder: String
    var dirId: String
    var dirPath: String
    var itemId: String
    var itemName: String
    var title: String
    var cover: String?
    var t: Double
    var d: Double
    var items: [MediaItem]
    var idx: Int
}

/// 首页：LISTENING ROOM 眉题 + 继续收听 Hero + 我的书架 + 我的来源。
@MainActor
struct HomeView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var router: AppRouter
    @Environment(\.colorScheme) private var scheme
    @AppStorage("ts_theme") private var themeMode: String = "auto"

    @State private var showAddSource = false
    @State private var editSource: Source?
    @State private var resumeBusy = false
    @State private var rescrapeTarget: AlbumMeta?
    @State private var rescrapeQuery: String = ""
    @State private var showRescrapeAlert = false

    var body: some View {
        let p = Theme.palette(scheme)
        ZStack {
            p.bg.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    header(p)
                    intro(p)
                    if let info = continueInfo {
                        ContinueHero(info: info, palette: p, busy: resumeBusy) {
                            resume(info)
                        }
                    }
                    bookshelfSection(p)
                    sourcesSection(p)
                    Text("支持夸克网盘与 WebDAV · 音频直连播放")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.text3)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 130)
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
        .alert("改名重刮", isPresented: $showRescrapeAlert) {
            TextField("书名", text: $rescrapeQuery)
            Button("取消", role: .cancel) { rescrapeTarget = nil }
            Button("重刮") {
                if let meta = rescrapeTarget {
                    rescrape(meta, query: rescrapeQuery)
                }
                rescrapeTarget = nil
            }
        } message: {
            Text("输入要搜索的书名（默认当前书名）")
        }
    }

    // MARK: - 顶部

    private func header(_ p: ThemePalette) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("LISTENING ROOM")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.7)
                    .foregroundStyle(p.text3)
                Text("听书")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(p.text)
                Text("\(store.sources.count) 个来源 · 本地直连")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text3)
            }
            Spacer(minLength: 0)
            iconButton(systemName: scheme == .dark ? "sun.max" : "moon", palette: p, hint: "切换深色模式") {
                themeMode = scheme == .dark ? "light" : "dark"
            }
            iconButton(systemName: "plus", palette: p, hint: "添加来源") {
                showAddSource = true
            }
        }
        .padding(.top, 4)
    }

    private func iconButton(systemName: String, palette p: ThemePalette, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(p.text)
                .frame(width: 38, height: 38)
                .background(Circle().fill(p.card))
                .overlay(Circle().strokeBorder(p.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hint)
    }

    private func intro(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("留一点时间，听个故事。")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(p.text)
            Text("从上次停下的那一句继续。")
                .font(.system(size: 13))
                .foregroundStyle(p.text2)
        }
    }

    // MARK: - 继续收听

    private func albumTitle(_ meta: AlbumMeta?, fallback: String) -> String {
        if let title = meta?.title, !title.isEmpty { return title }
        return fallback
    }

    private var continueInfo: ContinueInfo? {
        if let q = store.queue, !q.items.isEmpty, let src = store.source(id: q.srcId),
           q.idx >= 0, q.idx < q.items.count {
            let item = q.items[q.idx]
            let meta = store.albumMeta(srcId: q.srcId, folderId: q.dirId)
            let prog = store.progress(srcId: q.srcId, itemId: item.id)
            return ContinueInfo(
                srcId: q.srcId,
                folder: q.folder,
                dirId: q.dirId,
                dirPath: q.dirPath,
                itemId: item.id,
                itemName: item.name,
                title: albumTitle(meta, fallback: q.folder.isEmpty ? src.name : q.folder),
                cover: meta?.cover,
                t: prog?.t ?? 0,
                d: prog?.d ?? 0,
                items: q.items,
                idx: q.idx
            )
        }
        if let r = store.recent.first, let src = store.source(id: r.srcId) {
            let dirId: String
            if let saved = r.dirId, !saved.isEmpty {
                dirId = saved
            } else {
                switch src.type {
                case .quark: dirId = "0"
                case .webdav: dirId = "/"
                case .local: dirId = ""
                }
            }
            let meta = store.albumMeta(srcId: r.srcId, folderId: dirId)
            let prog = store.progress(srcId: r.srcId, itemId: r.id)
            return ContinueInfo(
                srcId: r.srcId,
                folder: r.folder ?? src.name,
                dirId: dirId,
                dirPath: r.dirPath ?? "",
                itemId: r.id,
                itemName: r.name,
                title: albumTitle(meta, fallback: r.folder ?? src.name),
                cover: meta?.cover,
                t: prog?.t ?? 0,
                d: prog?.d ?? 0,
                items: [],
                idx: 0
            )
        }
        return nil
    }

    private func resume(_ info: ContinueInfo) {
        guard let src = store.source(id: info.srcId) else {
            env.toasts.show("这个来源已被删除")
            return
        }
        if !info.items.isEmpty {
            player.startQueue(items: info.items, index: info.idx, startItemId: info.itemId, source: src, folder: info.folder, dirId: info.dirId, dirPath: info.dirPath)
            router.openPlayer()
            return
        }
        guard !resumeBusy else { return }
        resumeBusy = true
        Task {
            defer { resumeBusy = false }
            do {
                let result = try await env.resolver.listAll(source: src, dirId: info.dirId)
                let playable = MediaSorter.audioList(result.items)
                guard let idx = playable.firstIndex(where: { $0.id == info.itemId || $0.name == info.itemName }) else {
                    env.toasts.show("目录里没找到上次那一集")
                    return
                }
                player.startQueue(items: playable, index: idx, startItemId: info.itemId, source: src, folder: info.folder, dirId: info.dirId, dirPath: info.dirPath)
                router.openPlayer()
            } catch {
                env.toasts.show(error.localizedDescription)
            }
        }
    }

    // MARK: - 书架

    private var shelfEntries: [AlbumMeta] {
        let ids = Set(store.sources.map { $0.id })
        return store.meta.values
            .filter { ids.contains($0.srcId) && !$0.name.isEmpty }
            .sorted { $0.at > $1.at }
    }

    private func bookshelfSection(_ p: ThemePalette) -> some View {
        let entries = shelfEntries
        return VStack(alignment: .leading, spacing: 10) {
            if !entries.isEmpty {
                Text("我的书架")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.4)
                    .foregroundStyle(p.text3)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 14, alignment: .top)], alignment: .leading, spacing: 16) {
                    ForEach(entries, id: \.self) { meta in
                        AlbumCard(
                            meta: meta,
                            palette: p,
                            onOpen: { openAlbum(meta) },
                            onPlay: { playAlbum(meta) },
                            onRescrape: { beginRescrape(meta) },
                            onDelete: { deleteAlbumRecord(meta) }
                        )
                    }
                }
            }
        }
    }

    private func openAlbum(_ meta: AlbumMeta) {
        router.openBrowse(BrowseSeed(srcId: meta.srcId, dirId: meta.id, dirPath: meta.path, folder: meta.name))
    }

    private func playAlbum(_ meta: AlbumMeta) {
        guard let src = store.source(id: meta.srcId) else {
            env.toasts.show("这个来源已被删除")
            return
        }
        Task {
            do {
                let result = try await env.resolver.listAll(source: src, dirId: meta.id)
                let playable = MediaSorter.audioList(result.items)
                guard !playable.isEmpty else {
                    env.toasts.show("这个目录里没有可播放的音频")
                    return
                }
                // 只列一次目录：先起播再进播放器，返回时回首页（不在后台另开浏览页重复 listAll）
                player.startQueue(items: playable, index: 0, source: src, folder: meta.name, dirId: meta.id, dirPath: meta.path)
                router.openPlayer()
            } catch {
                env.toasts.show(error.localizedDescription)
            }
        }
    }

    private func beginRescrape(_ meta: AlbumMeta) {
        rescrapeTarget = meta
        rescrapeQuery = meta.title.isEmpty ? meta.name : meta.title
        showRescrapeAlert = true
    }

    private func rescrape(_ meta: AlbumMeta, query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyword = trimmed.isEmpty ? meta.name : trimmed
        Task {
            let outcome = await env.resolver.scrapeAlbum(folderName: keyword)
            var record = store.albumMeta(srcId: meta.srcId, folderId: meta.id) ?? meta
            let folderCover = record.coverFrom == "folder" && !record.cover.isEmpty
            if !folderCover {
                record.cover = outcome.cover
                record.coverFrom = nil
            }
            record.title = outcome.title.isEmpty ? keyword : outcome.title
            record.author = outcome.author
            record.narrator = outcome.narrator
            record.desc = outcome.desc
            record.url = outcome.url
            record.failed = outcome.failed
            record.at = Date().timeIntervalSince1970 * 1000
            store.setAlbumMeta(record, srcId: meta.srcId, folderId: meta.id)
            if !outcome.cover.isEmpty && !folderCover {
                env.covers.load(coverURL: outcome.cover)
            }
            env.toasts.show(outcome.failed ? "未找到「\(keyword)」，保留原名" : "已更新《\(record.title)》")
        }
    }

    private func deleteAlbumRecord(_ meta: AlbumMeta) {
        store.removeAlbumMeta(srcId: meta.srcId, folderId: meta.id)
        env.toasts.show("已删除刮削记录（网盘文件未动）")
    }

    // MARK: - 我的来源

    private func sourcesSection(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("我的来源")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(p.text3)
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
}

// MARK: - 继续收听 Hero

@MainActor
private struct ContinueHero: View {
    let info: ContinueInfo
    let palette: ThemePalette
    let busy: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                BookCoverView(title: info.title, coverURL: info.cover, cornerRadius: 10)
                    .frame(width: 78, height: 78)
                    .shadow(color: palette.shadowBook, radius: 12, x: 0, y: 6)
                VStack(alignment: .leading, spacing: 5) {
                    Text("继续收听")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(1.1)
                        .foregroundStyle(palette.accent)
                    Text(info.title)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Text(info.itemName)
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                    progressRow
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(palette.accent)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(palette.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
            .shadow(color: palette.shadowSoft, radius: 14, x: 0, y: 6)
            .opacity(busy ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private var progressRow: some View {
        let ratio: Double = info.d > 0 ? min(1, max(0, info.t / info.d)) : 0
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.line).frame(height: 3)
                    Capsule().fill(palette.accent).frame(width: geo.size.width * ratio, height: 3)
                }
            }
            .frame(height: 3)
            HStack(spacing: 0) {
                Text("已听 \(TSFormat.mmss(info.t))")
                Spacer()
                Text(info.d > 0 ? "共 \(TSFormat.mmss(info.d))" : "未开始")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(palette.text3)
        }
    }
}

// MARK: - 书架卡片

@MainActor
private struct AlbumCard: View {
    let meta: AlbumMeta
    let palette: ThemePalette
    let onOpen: () -> Void
    let onPlay: () -> Void
    let onRescrape: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                Button(action: onOpen) {
                    BookCoverView(title: title, coverURL: meta.cover, cornerRadius: 10)
                        .shadow(color: palette.shadowSoft, radius: 8, x: 0, y: 4)
                }
                .buttonStyle(.plain)
                Button(action: onPlay) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(palette.accent))
                }
                .buttonStyle(.plain)
                .padding(6)
                .accessibilityLabel("播放《\(title)》")
            }
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.text)
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(palette.text3)
                .lineLimit(1)
        }
        .contextMenu {
            Button {
                onRescrape()
            } label: {
                Label("改名重刮", systemImage: "sparkles")
            }
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("删除记录（不动网盘文件）", systemImage: "trash")
            }
        }
    }

    private var title: String {
        meta.title.isEmpty ? meta.name : meta.title
    }

    private var subtitle: String {
        if !meta.author.isEmpty && !meta.narrator.isEmpty { return "\(meta.author) · \(meta.narrator)" }
        if !meta.author.isEmpty { return meta.author }
        if !meta.narrator.isEmpty { return meta.narrator }
        if meta.failed == true { return "用原名" }
        return meta.srcName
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
