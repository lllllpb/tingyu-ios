import SwiftUI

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
    @Environment(\.bottomChromeHeight) private var bottomChromeHeight

    @State private var stack: [BrowseCrumb] = []
    @State private var pageSafeBottom: CGFloat = 0
    @State private var items: [MediaItem] = []
    /// 已加载目录的列表缓存：返回上一层 / 点路径段时立刻恢复旧列表，等新结果到达再替换。
    @State private var itemsCache: [String: [MediaItem]] = [:]
    @State private var loading = false
    @State private var errorText: String?
    @State private var search: String = ""
    @State private var showScrape = false
    @State private var scrapeTargets: [ScrapeTarget] = []
    @State private var initialized = false
    @State private var introExpanded = false
    @State private var selecting = false
    @State private var selectedDirIds: [String] = []
    @State private var showFolderMerge = false

    var body: some View {
        let p = Theme.palette(scheme)
        let visible = MediaSorter.search(MediaSorter.browseList(items), query: search)
        ZStack {
            Theme.pageBackground(p).ignoresSafeArea()
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    topbar(p)
                    searchBar(p)
                    summaryBar(p, visible: visible, proxy: proxy)
                    if let book = currentBook, hasBookMeta(book) {
                        bookIntroCard(book, p)
                    }
                    content(p, visible: visible, proxy: proxy)
                    // 合并操作条参与 VStack 布局（不再用嵌套 safeAreaInset，避免被外层迷你条盖住）
                    if selecting && !selectedDirIds.isEmpty {
                        mergeBar(p)
                    }
                }
                .onAppear { bootstrapIfNeeded() }
            }
        }
        .padding(.bottom, bottomChromeExtra(chrome: bottomChromeHeight, safeBottom: pageSafeBottom))
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: PageSafeBottomPreferenceKey.self, value: geo.safeAreaInsets.bottom)
            }
        )
        .onPreferenceChange(PageSafeBottomPreferenceKey.self) { pageSafeBottom = $0 }
        .background(SwipeBackEnabler(enabled: initialized && stack.count <= 1))
        // 子目录层左缘右滑 = 返回上一层目录；simultaneous 不占用返回键/列表/书卡的点击命中。
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard stack.count > 1,
                          value.startLocation.x < 28,
                          value.translation.width > 70,
                          abs(value.translation.height) < abs(value.translation.width) else { return }
                    goBack()
                }
        )
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showScrape) {
            BatchScrapeSheet(sourceId: seed.srcId, sourceName: store.source(id: seed.srcId)?.name ?? "", targets: scrapeTargets, parentDirId: currentParentDirId, parentPath: currentCrumb.path)
                .environmentObject(env)
                .environmentObject(store)
        }
        .sheet(isPresented: $showFolderMerge, onDismiss: {
            selectedDirIds.removeAll()
            selecting = false
        }) {
            FolderMergeSheet(
                sourceId: seed.srcId,
                parentPath: currentCrumb.path,
                parentName: effectiveCurrentBookName,
                selections: orderedMergeSelections,
                parentDirId: currentParentDirId
            )
            .environmentObject(env)
            .environmentObject(store)
        }
    }

    // MARK: - 状态计算

    private var source: Source? { store.source(id: seed.srcId) }
    private var currentCrumb: BrowseCrumb { stack.last ?? BrowseCrumb(id: seed.dirId, path: seed.dirPath, name: seed.folder) }
    private var currentName: String { currentCrumb.name }
    /// 面包屑路径键：切目录即重建列表 ScrollView，丢掉旧 contentOffset（否则长列表进短目录整页空白）。
    private var crumbKey: String { stack.map { $0.id }.joined(separator: "/") }

    /// 当前浏览目录的 dirId（根目录归一为 source.id，与 Book.dirId 口径一致）。
    private var currentParentDirId: String {
        LibraryScanner.isRootDirId(currentCrumb.id, sourceId: seed.srcId) ? seed.srcId : currentCrumb.id
    }

    /// 当前位于分卷/容器子目录时解析出的父书名（如 1-400 → 我的26岁女房客）；不越界取来源根名。
    private var effectiveCurrentBookName: String {
        let raw = currentName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LibraryScanner.isVolumeOrContainerName(raw) else { return raw }
        if stack.count >= 2 {
            for i in stride(from: stack.count - 2, through: 1, by: -1) {
                let cName = stack[i].name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cName.isEmpty, !LibraryScanner.isVolumeOrContainerName(cName),
                      !LibraryScanner.isJunkDirectory(cName), !LibraryScanner.isAuxiliaryDirectoryName(cName) else { continue }
                return cName
            }
        }
        return LibraryScanner.effectiveBookName(folderName: raw, dirPath: currentCrumb.path)
    }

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
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                iconButton("chevron.left", p, "返回") { goBack() }
                pathBar(p)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                libraryMenu(p)
                iconButton(selecting ? "checkmark.circle.fill" : "checkmark.circle", p, selecting ? "完成多选" : "多选目录") {
                    toggleSelectMode()
                }
                iconButton("sparkles", p, "批量刮削") { openScrape() }
                iconButton("play.fill", p, "播放全部") { playAll() }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    /// Windows 式分段路径：段 = 当前 stack（根段为来源名），点任意段截断回溯并重新加载。
    private func pathBar(_ p: ThemePalette) -> some View {
        let segs = BrowsePath.segments(rootName: seed.folder.isEmpty ? (source?.name ?? "") : seed.folder, stack: stack)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(segs.enumerated()), id: \.offset) { idx, seg in
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(p.text3)
                        }
                        let current = idx == segs.count - 1
                        Button {
                            jumpToSegment(idx)
                        } label: {
                            Text(seg.name)
                                .font(.system(size: current ? 14 : 12.5, weight: current ? .semibold : .medium))
                                .foregroundStyle(current ? p.text : p.text2)
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(current ? p.card : Color.clear))
                                .overlay(Capsule().strokeBorder(current ? p.line : Color.clear, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("跳到 \(seg.name)")
                        .id("path-\(idx)")
                    }
                }
                .padding(.horizontal, 4)
            }
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card.opacity(0.65)))
            .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            .onAppear { scrollPathToLast(proxy, count: segs.count, animated: false) }
            .onChange(of: crumbKey) { _ in
                let count = BrowsePath.segments(rootName: seed.folder.isEmpty ? (source?.name ?? "") : seed.folder, stack: stack).count
                scrollPathToLast(proxy, count: count, animated: true)
            }
        }
    }

    private func scrollPathToLast(_ proxy: ScrollViewProxy, count: Int, animated: Bool) {
        guard count > 0 else { return }
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo("path-\(count - 1)", anchor: .trailing)
                }
            } else {
                proxy.scrollTo("path-\(count - 1)", anchor: .trailing)
            }
        }
    }

    private func libraryMenu(_ p: ThemePalette) -> some View {
        Menu {
            Button {
                bindAsLibraryRoot()
            } label: {
                Label("设为书库目录（整库扫描）", systemImage: "folder.badge.plus")
            }
            Button {
                importCurrentAsSingleBook()
            } label: {
                Label("仅将当前目录加入书架", systemImage: "books.vertical")
            }
        } label: {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(p.text)
                .frame(width: 36, height: 36)
                .background(Circle().fill(p.card))
                .overlay(Circle().strokeBorder(p.line, lineWidth: 1))
        }
        .accessibilityLabel("书库目录")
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
            if selecting {
                Text("多选目录 · 已选 \(selectedDirIds.count) 个")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.accent)
                Spacer()
                Button("完成") { toggleSelectMode() }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.text2)
                    .buttonStyle(.plain)
            } else {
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
            .padding(.bottom, 16)
        }
        .id(crumbKey)
    }

    @ViewBuilder
    private func row(_ item: MediaItem, p: ThemePalette) -> some View {
        if item.dir {
            if selecting {
                selectableDirRow(item, p)
            } else {
            HStack(spacing: 4) {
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
                    .padding(.leading, 16)
                    .padding(.trailing, 4)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    addSingleBook(item)
                } label: {
                    Text("加入书架")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(p.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(p.accentTint))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 12)
                .accessibilityLabel("将 \(item.name) 加入书架")
            }
            .contextMenu {
                Button {
                    enter(item)
                } label: {
                    Label("打开", systemImage: "folder")
                }
                Button {
                    addSingleBook(item)
                } label: {
                    Label("加入书架", systemImage: "books.vertical")
                }
            }
            }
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
        // rootless（详情页进入）只建 seed 一层，返回即 dismiss() 回详情页；普通入口维持 [根, seed] 两层。
        stack = BrowsePath.initialStack(
            rootName: src.name,
            sourceId: src.id,
            dirId: seed.dirId,
            dirPath: seed.dirPath,
            folder: seed.folder,
            rootless: seed.rootless
        )
        load()
    }

    private func cacheKey(_ crumb: BrowseCrumb) -> String {
        crumb.id.isEmpty ? "__root__" : crumb.id
    }

    private func goBack() {
        if stack.count > 1 {
            stack.removeLast()
            search = ""
            errorText = nil
            items = itemsCache[cacheKey(currentCrumb)] ?? []
            env.log.append("browse.enter back=1 depth=\(stack.count) dir=\(currentCrumb.id) rows=\(MediaSorter.browseList(items).count)")
            load()
        } else {
            dismiss()
        }
    }

    /// 点路径第 index 段：截断 stack 到该层，立刻恢复已缓存列表并重新加载。
    private func jumpToSegment(_ index: Int) {
        guard BrowsePath.canJump(stack, to: index) else { return }
        let target = BrowsePath.truncated(stack, to: index)
        guard let crumb = target.last else { return }
        stack = target
        search = ""
        errorText = nil
        selecting = false
        selectedDirIds.removeAll()
        items = itemsCache[cacheKey(crumb)] ?? []
        env.log.append("browse.jump depth=\(stack.count) dir=\(crumb.id) rows=\(MediaSorter.browseList(items).count)")
        load()
    }

    private func enter(_ item: MediaItem) {
        if loading { return }
        stack.append(BrowseCrumb(id: dirId(for: item), path: item.path, name: item.name))
        search = ""
        errorText = nil
        items = itemsCache[cacheKey(currentCrumb)] ?? []
        env.log.append("browse.enter back=0 depth=\(stack.count) dir=\(dirId(for: item)) name=\(item.name) rows=\(MediaSorter.browseList(items).count)")
        load()
    }

    private func load() {
        guard let src = source else {
            errorText = "这个来源已被删除"
            return
        }
        let dirId = currentCrumb.id
        let crumb = currentCrumb
        let cacheId = cacheKey(crumb)
        loading = true
        errorText = nil
        Task {
            do {
                let result = try await env.resolver.listAll(source: src, dirId: dirId)
                // 切目录途中返回的老结果丢弃
                guard currentCrumb.id == dirId else { return }
                items = result.items
                itemsCache[cacheId] = result.items
                env.log.append("browse.load dir=\(dirId) items=\(result.items.count) visible=\(MediaSorter.browseList(result.items).count)")
                env.log.append("browse.rows depth=\(stack.count) dir=\(dirId) items=\(items.count) visible=\(MediaSorter.browseList(items).count)")
                loading = false
                if let fresh = result.refreshedBookmark, src.type == .local, fresh != src.bookmark {
                    var updated = src
                    updated.bookmark = fresh
                    store.updateSource(updated)
                }
                maybeSetFolderCover(source: src, items: result.items)
            } catch {
                guard currentCrumb.id == dirId else { return }
                loading = false
                if items.isEmpty {
                    errorText = error.localizedDescription
                } else {
                    // 返回上一层失败：保留旧列表并提示（不清空整页）
                    env.toasts.show("刷新目录失败：\(error.localizedDescription)")
                }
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
        if let volumeBook = matchingVolumeBook(source: src) {
            playBookQueue(volumeBook, source: src, startItem: item)
            return
        }
        let playable = MediaSorter.audioList(items)
        guard let idx = playable.firstIndex(where: { $0.id == item.id && $0.name == item.name }) else {
            env.toasts.show("这个目录里没有可播放的音频")
            return
        }
        player.startQueue(items: playable, index: idx, startItemId: item.id, source: src, folder: currentFolderName, dirId: currentCrumb.id, dirPath: currentCrumb.path)
        router.openPlayer()
    }

    private func playAll() {
        guard let src = source else { return }
        if let volumeBook = matchingVolumeBook(source: src) {
            playBookQueue(volumeBook, source: src, startItem: nil)
            return
        }
        let playable = MediaSorter.audioList(items)
        guard !playable.isEmpty else {
            env.toasts.show("这个目录里没有可播放的音频")
            return
        }
        player.startQueue(items: playable, index: 0, source: src, folder: currentFolderName, dirId: currentCrumb.id, dirPath: currentCrumb.path)
        router.openPlayer()
    }

    /// 当前目录（或当前所在分卷目录）对应的分卷书；手动合并书按其父目录（parentDirId / parentPath）命中。
    private func matchingVolumeBook(source src: Source) -> Book? {
        let raw = currentCrumb.id
        let normalized = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(raw, sourceId: src.id))
        var candidates = [normalized, raw]
        if normalized.isEmpty { candidates.append(src.id) }
        for candidate in candidates {
            if let book = store.book(id: Book.makeId(sourceId: src.id, dirId: candidate)),
               let volumes = book.volumeDirs, !volumes.isEmpty {
                return book
            }
        }
        if let book = store.books.first(where: { book in
            guard book.sourceId == src.id, let volumes = book.volumeDirs else { return false }
            return volumes.contains { volume in
                let vid = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(volume.dirId, sourceId: src.id))
                return vid == normalized || volume.dirId == raw
            }
        }) {
            return book
        }
        // 手动合并书的 dirId 是合成值（merge-…），浏览其父目录时按合并记录的 parentDirId / 父目录路径命中整本合并书。
        for record in store.manualMerges where record.sourceId == src.id {
            guard let book = store.book(id: record.mergedBookId),
                  let volumes = book.volumeDirs, !volumes.isEmpty else { continue }
            if let pid = record.parentDirId?.trimmingCharacters(in: .whitespacesAndNewlines), !pid.isEmpty {
                let normPid = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(pid, sourceId: src.id))
                if normPid == normalized || pid == raw { return book }
            }
            if !currentCrumb.path.isEmpty, !book.dirPath.isEmpty,
               FolderMergePaths.samePath(book.dirPath, currentCrumb.path) {
                return book
            }
        }
        return nil
    }

    /// 当前目录书名的统一口径：已有书记录用 `book.folderName`（与书架起播的 ab/缓存键一致），否则按目录名推导。
    private var currentFolderName: String {
        if let book = currentBook, !book.folderName.isEmpty { return book.folderName }
        return effectiveCurrentBookName
    }

    private func playBookQueue(_ book: Book, source src: Source, startItem: MediaItem?) {
        Task {
            do {
                let queue = try await env.resolver.audioItems(forBook: book, source: src)
                guard !queue.isEmpty else {
                    env.toasts.show("这本书里没有可播放的音频")
                    return
                }
                let startIndex: Int
                if let startItem,
                   let idx = queue.firstIndex(where: { $0.id == startItem.id && $0.name == startItem.name }) {
                    startIndex = idx
                } else {
                    startIndex = 0
                }
                let folder = book.folderName.isEmpty ? book.displayTitle : book.folderName
                player.startQueue(items: queue, index: startIndex, startItemId: startItem?.id, source: src, folder: folder, dirId: book.dirId, dirPath: book.dirPath)
                router.openPlayer()
            } catch {
                env.toasts.show(error.localizedDescription)
            }
        }
    }

    private func addSingleBook(_ item: MediaItem) {
        guard let src = source else {
            env.toasts.show("这个来源已被删除")
            return
        }
        let cleanId = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(dirId(for: item), sourceId: src.id))
        let path = LibraryScanner.childDirPath(parent: currentCrumb.path, childName: item.name)
        // 夸克条目 path 常为空：用当前面包屑名补出可回溯的目录路径再取父书名
        let logicalParent = currentCrumb.path.isEmpty ? currentCrumb.name : currentCrumb.path
        let logicalPath = LibraryScanner.childDirPath(parent: logicalParent, childName: item.name)
        let targetName = LibraryScanner.isVolumeOrContainerName(item.name)
            ? LibraryScanner.effectiveBookName(folderName: item.name, dirPath: logicalPath)
            : item.name
        env.library.importSingleBook(source: src, dirId: cleanId, dirPath: path, name: targetName)
        env.toasts.show("正在将「\(targetName)」加入书架并刮削…")
    }

    private func importCurrentAsSingleBook() {
        guard let src = source else {
            env.toasts.show("这个来源已被删除")
            return
        }
        let rawId = currentCrumb.id
        let cleanId = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(rawId, sourceId: src.id))
        let isRootLevel = rawId.isEmpty || rawId == src.id || cleanId.isEmpty
        let displayName = isRootLevel ? src.name : effectiveCurrentBookName
        env.library.importSingleBook(source: src, dirId: cleanId, dirPath: currentCrumb.path, name: displayName)
        env.toasts.show("正在将「\(displayName)」加入书架并刮削…")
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

    // MARK: - 书籍简介卡（进入书目录顶部，紧凑可折叠）

    /// 当前目录（或分卷目录）对应的书架 Book。
    private var currentBook: Book? {
        let raw = currentCrumb.id
        let normalized = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(raw, sourceId: seed.srcId))
        if let book = store.book(id: Book.makeId(sourceId: seed.srcId, dirId: normalized)) { return book }
        if normalized != raw, let book = store.book(id: Book.makeId(sourceId: seed.srcId, dirId: raw)) { return book }
        return nil
    }

    private func hasBookMeta(_ book: Book) -> Bool {
        !book.author.isEmpty || !book.narrator.isEmpty || !book.desc.isEmpty || !(book.category ?? "").isEmpty
    }

    private func bookIntroCard(_ book: Book, _ p: ThemePalette) -> some View {
        var metaParts: [String] = []
        if !book.author.isEmpty { metaParts.append(book.author) }
        if !book.narrator.isEmpty { metaParts.append("演播 " + book.narrator) }
        let meta = metaParts.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(book.displayTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let category = book.category, !category.isEmpty {
                    Text(category)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(p.accentTint))
                }
                if !book.desc.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { introExpanded.toggle() }
                    } label: {
                        Image(systemName: introExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.text3)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if !meta.isEmpty {
                Text(meta)
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text3)
                    .lineLimit(1)
            }
            if !book.desc.isEmpty {
                Text(book.desc)
                    .font(.system(size: 12))
                    .foregroundStyle(p.text2)
                    .lineSpacing(2)
                    .lineLimit(introExpanded ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }

    private func selectableDirRow(_ item: MediaItem, _ p: ThemePalette) -> some View {
        let selected = selectedDirIds.contains(dirId(for: item))
        return Button {
            toggleDirSelection(item)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(selected ? p.accent : p.line2)
                Image(systemName: "folder.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(p.accent)
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                    Text(selected ? "已选入合并" : "点选目录加入合并")
                        .font(.system(size: 11))
                        .foregroundStyle(p.text3)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggleSelectMode() {
        selecting.toggle()
        if !selecting { selectedDirIds.removeAll() }
    }

    private func toggleDirSelection(_ item: MediaItem) {
        let id = dirId(for: item)
        if let idx = selectedDirIds.firstIndex(of: id) {
            selectedDirIds.remove(at: idx)
        } else {
            selectedDirIds.append(id)
        }
    }

    private var orderedMergeSelections: [FolderMergeSelection] {
        let dirs = MediaSorter.browseSort(items.filter { $0.dir })
        return selectedDirIds.compactMap { id in
            guard let item = dirs.first(where: { dirId(for: $0) == id }) else { return nil }
            let path = item.path.isEmpty
                ? LibraryScanner.childDirPath(parent: currentCrumb.path, childName: item.name)
                : item.path
            return FolderMergeSelection(dirId: id, dirPath: path, name: item.name)
        }
    }

    private func mergeBar(_ p: ThemePalette) -> some View {
        HStack {
            Text("已选 \(selectedDirIds.count) 个目录")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(p.text2)
            Spacer()
            Button {
                showFolderMerge = true
            } label: {
                Label("合并为书", systemImage: "rectangle.stack.badge.plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(p.accent))
            }
            .buttonStyle(.plain)
            .disabled(selectedDirIds.count < 2)
            .opacity(selectedDirIds.count < 2 ? 0.5 : 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private func openScrape() {
        let folders = MediaSorter.browseSort(items.filter { $0.dir }).map { item in
            ScrapePlanFolder(id: dirId(for: item), name: item.name, path: item.path.isEmpty ? item.id : item.path)
        }
        let crumbs = stack.map { ScrapePlanCrumb(id: $0.id, name: $0.name, path: $0.path) }
        let planned = ScrapeTargetPlanner.plan(
            sourceId: seed.srcId,
            currentId: currentCrumb.id,
            currentName: currentName,
            currentPath: currentCrumb.path,
            subfolders: folders,
            breadcrumbs: crumbs
        )
        scrapeTargets = planned.map { ScrapeTarget(id: $0.id, name: $0.name, path: $0.path) }
        showScrape = true
    }
}
