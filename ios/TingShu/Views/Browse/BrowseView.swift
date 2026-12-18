import SwiftUI

struct BrowseCrumb: Hashable {
    var id: String
    var path: String
    var name: String
}

/// 浏览页：面包屑、目录内搜索（不改播放队列）、定位当前、批量刮削、全部播放、扩展格式角标。
@MainActor
struct BrowseView: View {
    let seed: BrowseSeed

    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var stack: [BrowseCrumb] = []
    @State private var items: [MediaItem] = []
    @State private var loading = false
    @State private var errorText: String?
    @State private var search: String = ""
    @State private var showScrape = false
    @State private var scrapeTargets: [ScrapeTarget] = []
    @State private var initialized = false

    var body: some View {
        let p = Theme.palette(scheme)
        let visible = MediaSorter.search(MediaSorter.browseList(items), query: search)
        ZStack {
            p.bg.ignoresSafeArea()
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    topbar(p)
                    searchBar(p)
                    summaryBar(p, visible: visible, proxy: proxy)
                    content(p, visible: visible, proxy: proxy)
                }
                .onAppear { bootstrapIfNeeded() }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showScrape) {
            BatchScrapeSheet(sourceId: seed.srcId, sourceName: store.source(id: seed.srcId)?.name ?? "", targets: scrapeTargets)
                .environmentObject(env)
                .environmentObject(store)
        }
    }

    // MARK: - 状态计算

    private var source: Source? { store.source(id: seed.srcId) }
    private var currentCrumb: BrowseCrumb { stack.last ?? BrowseCrumb(id: seed.dirId, path: seed.dirPath, name: seed.folder) }
    private var currentName: String { currentCrumb.name }
    private var crumbSub: String { stack.map { $0.name }.joined(separator: " / ") }

    private var currentQueueItem: MediaItem? {
        guard player.queueIndex >= 0, player.queueIndex < player.queue.count else { return nil }
        return player.queue[player.queueIndex]
    }

    private func isCurrent(_ item: MediaItem) -> Bool {
        guard let cur = currentQueueItem, player.currentSource?.id == seed.srcId else { return false }
        return item.id == cur.id && item.name == cur.name
    }

    private func rowId(_ item: MediaItem) -> String {
        (item.dir ? "d:" : "a:") + item.id + "|" + item.name
    }

    private func dirId(for item: MediaItem) -> String {
        item.path.isEmpty ? item.id : item.path
    }

    // MARK: - 顶部

    private func topbar(_ p: ThemePalette) -> some View {
        HStack(spacing: 8) {
            iconButton("chevron.left", p, "返回") { goBack() }
            VStack(spacing: 2) {
                Text(currentName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                Text(crumbSub)
                    .font(.system(size: 11))
                    .foregroundStyle(p.text3)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            iconButton("folder.badge.plus", p, "设为书库目录") { bindAsLibraryRoot() }
            iconButton("sparkles", p, "批量刮削") { openScrape() }
            iconButton("play.fill", p, "播放全部") { playAll() }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private func iconButton(_ systemName: String, _ p: ThemePalette, _ hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(p.text)
                .frame(width: 36, height: 36)
                .background(Circle().fill(p.card))
                .overlay(Circle().strokeBorder(p.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hint)
    }

    private func searchBar(_ p: ThemePalette) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(p.text3)
            TextField("搜索当前目录", text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .font(.system(size: 14))
                .foregroundStyle(p.text)
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Text("清除")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private func summaryBar(_ p: ThemePalette, visible: [MediaItem], proxy: ScrollViewProxy) -> some View {
        let audioCount = visible.filter { !$0.dir }.count
        let dirCount = visible.filter { $0.dir }.count
        return HStack {
            Text("\(audioCount) 集 · \(dirCount) 个文件夹")
                .font(.system(size: 12))
                .foregroundStyle(p.text2)
            Spacer()
            Button {
                locateCurrent(visible: visible, proxy: proxy)
            } label: {
                Label("定位当前", systemImage: "location")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.accent)
            }
            .buttonStyle(.plain)
            .disabled(currentQueueItem == nil)
            .opacity(currentQueueItem == nil ? 0.4 : 1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    // MARK: - 列表

    @ViewBuilder
    private func content(_ p: ThemePalette, visible: [MediaItem], proxy: ScrollViewProxy) -> some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 0) {
                if loading && items.isEmpty {
                    ProgressView()
                        .padding(.top, 48)
                    Text("正在读取目录…")
                        .font(.system(size: 12))
                        .foregroundStyle(p.text3)
                        .padding(.top, 8)
                } else if let errorText {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 26))
                            .foregroundStyle(p.err)
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(p.text2)
                            .multilineTextAlignment(.center)
                        Button("重试") { load() }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(p.accent)
                            .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 30)
                    .padding(.top, 50)
                } else if visible.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: search.isEmpty ? "tray" : "magnifyingglass")
                            .font(.system(size: 24))
                            .foregroundStyle(p.text3)
                        Text(search.isEmpty ? "这个目录里还没有音频" : "没有匹配「\(search)」的条目")
                            .font(.system(size: 13))
                            .foregroundStyle(p.text2)
                    }
                    .padding(.top, 50)
                } else {
                    ForEach(visible, id: \.self) { item in
                        row(item, p: p)
                            .id(rowId(item))
                        Divider()
                            .overlay(p.line)
                            .padding(.leading, 60)
                    }
                }
            }
            .padding(.bottom, 130)
        }
    }

    @ViewBuilder
    private func row(_ item: MediaItem, p: ThemePalette) -> some View {
        if item.dir {
            Button {
                enter(item)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(p.accent)
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(p.text)
                            .lineLimit(1)
                        Text("文件夹")
                            .font(.system(size: 11))
                            .foregroundStyle(p.text3)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.text3)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            let playing = isCurrent(item)
            Button {
                play(item)
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        if playing {
                            EQBarsView(color: p.accent)
                        } else {
                            Image(systemName: "play.circle")
                                .font(.system(size: 19))
                                .foregroundStyle(p.text3)
                        }
                    }
                    .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(playing ? p.accent : p.text)
                                .lineLimit(1)
                            if item.needsTranscode {
                                Text("扩展格式")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(p.text3)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(p.card2))
                            }
                        }
                        Text(subLine(item))
                            .font(.system(size: 11))
                            .foregroundStyle(p.text3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func subLine(_ item: MediaItem) -> String {
        let prog = store.progress(srcId: seed.srcId, itemId: item.id)
        if let prog, prog.finished == true { return "已听完" }
        if let prog, prog.t > 0 { return "已听 \(TSFormat.mmss(prog.t))" }
        if item.size > 0 { return TSFormat.bytes(item.size) }
        return item.ext.isEmpty ? "音频" : item.ext.uppercased()
    }

    // MARK: - 行为

    private func bootstrapIfNeeded() {
        guard !initialized else { return }
        initialized = true
        guard let src = source else {
            errorText = "这个来源已被删除"
            return
        }
        var initial: [BrowseCrumb] = [BrowseCrumb(id: "", path: "", name: src.name)]
        // 根目录专辑存的是 metaId == src.id，不能当 dirId 传给后端
        if !seed.dirId.isEmpty && seed.dirId != src.id {
            initial.append(BrowseCrumb(id: seed.dirId, path: seed.dirPath, name: seed.folder.isEmpty ? src.name : seed.folder))
        }
        stack = initial
        load()
    }

    private func goBack() {
        if stack.count > 1 {
            stack.removeLast()
            search = ""
            items = []
            load()
        } else {
            dismiss()
        }
    }

    private func enter(_ item: MediaItem) {
        if loading { return }
        stack.append(BrowseCrumb(id: dirId(for: item), path: item.path, name: item.name))
        search = ""
        items = []
        load()
    }

    private func load() {
        guard let src = source else {
            errorText = "这个来源已被删除"
            return
        }
        let dirId = currentCrumb.id
        loading = true
        errorText = nil
        Task {
            do {
                let result = try await env.resolver.listAll(source: src, dirId: dirId)
                // 切目录途中返回的老结果丢弃
                guard currentCrumb.id == dirId else { return }
                items = result.items
                loading = false
                if let fresh = result.refreshedBookmark, src.type == .local, fresh != src.bookmark {
                    var updated = src
                    updated.bookmark = fresh
                    store.updateSource(updated)
                }
                maybeSetFolderCover(source: src, items: result.items)
            } catch {
                guard currentCrumb.id == dirId else { return }
                items = []
                loading = false
                errorText = error.localizedDescription
            }
        }
    }

    /// 目录自带图优先当封面（cover|folder|poster|封面|front），仅对含音频的专辑目录生效。
    private func maybeSetFolderCover(source src: Source, items: [MediaItem]) {
        guard !MediaSorter.audioList(items).isEmpty else { return }
        guard let coverItem = MediaSorter.pickFolderCover(items) else { return }
        let crumb = currentCrumb
        // 与播放器 currentDirId 归一规则一致：根目录空 id 用 source.id
        let metaId = crumb.id.isEmpty ? src.id : crumb.id
        if let existing = store.albumMeta(srcId: src.id, folderId: metaId), existing.coverFrom == "folder" { return }
        Task {
            do {
                let resolved = try await env.resolver.resolve(source: src, item: coverItem)
                store.setFolderCover(
                    srcId: src.id,
                    srcName: src.name,
                    dirId: metaId,
                    dirName: crumb.name,
                    dirPath: crumb.path,
                    coverURL: resolved.url
                )
                env.covers.load(coverURL: resolved.url, headers: resolved.headers, bookmark: src.type == .local ? src.bookmark : nil)
            } catch {
                // 目录图获取失败不影响浏览
            }
        }
    }

    private func play(_ item: MediaItem) {
        guard let src = source else { return }
        let playable = MediaSorter.audioList(items)
        guard let idx = playable.firstIndex(where: { $0.id == item.id && $0.name == item.name }) else { return }
        player.startQueue(items: playable, index: idx, startItemId: item.id, source: src, folder: currentName, dirId: currentCrumb.id, dirPath: currentCrumb.path)
        router.openPlayer()
    }

    private func playAll() {
        guard let src = source else { return }
        let playable = MediaSorter.audioList(items)
        guard !playable.isEmpty else {
            env.toasts.show("这个目录里没有可播放的音频")
            return
        }
        player.startQueue(items: playable, index: 0, source: src, folder: currentName, dirId: currentCrumb.id, dirPath: currentCrumb.path)
        router.openPlayer()
    }

    private func locateCurrent(visible: [MediaItem], proxy: ScrollViewProxy) {
        guard let cur = currentQueueItem else { return }
        guard let match = visible.first(where: { $0.id == cur.id && $0.name == cur.name }) else {
            env.toasts.show("当前播放的条目不在这个目录里")
            return
        }
        withAnimation(.easeInOut(duration: 0.25)) {
            proxy.scrollTo(rowId(match), anchor: .center)
        }
    }

    /// 将当前目录绑定为书库根并立即扫描 + 自动刮削。
    private func bindAsLibraryRoot() {
        guard let src = source else {
            env.toasts.show("这个来源已被删除")
            return
        }
        let rawId = currentCrumb.id
        let normalized = MediaResolver.normalizeDirId(rawId, sourceId: src.id)
        let cleanDirId = LibraryRoot.normalizedDirId(normalized)
        let isRootLevel = rawId.isEmpty || rawId == src.id || cleanDirId.isEmpty
        let displayName = isRootLevel ? src.name : currentName
        let root = store.bindLibraryRoot(
            sourceId: src.id,
            dirId: cleanDirId,
            dirPath: currentCrumb.path,
            displayName: displayName
        )
        env.library.scan(root: root)
        env.toasts.show("已设为书库目录「\(root.displayName)」，开始扫描并自动刮削…")
    }

    private func openScrape() {
        let subfolders = MediaSorter.browseSort(items.filter { $0.dir })
        if subfolders.isEmpty {
            let metaId = currentCrumb.id.isEmpty ? seed.srcId : currentCrumb.id
            scrapeTargets = [ScrapeTarget(id: metaId, name: currentName, path: currentCrumb.path)]
        } else {
            scrapeTargets = subfolders.map { item in
                ScrapeTarget(id: dirId(for: item), name: item.name, path: item.path.isEmpty ? item.id : item.path)
            }
        }
        showScrape = true
    }
}
