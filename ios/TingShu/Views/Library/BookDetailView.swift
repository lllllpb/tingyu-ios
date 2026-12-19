import SwiftUI

private enum BookDetailTab: String, CaseIterable {
    case chapters
    case files

    var title: String {
        switch self {
        case .chapters: return "章节"
        case .files: return "文件"
        }
    }
}

/// 书籍详情页（阶段 C 参照清爽玻璃态截图；阶段 E 增加章节缓存 SWR / 上次播放自动定位 / 自定义封面）。
/// 顶部返回 + 右药丸（重新刮削 / 更多）；居中大圆角方封（点击设自定义封面）+ 粗体书名 + 副标 + 全宽「继续播放 · 第 N 集」；
/// 药丸分段（章节 | 文件）：章节列表 `LazyVStack` + 预计算编号，仅可见行观察播放器，避免 0.5s 进度刷新拖垮主线程。
@MainActor
struct BookDetailView: View {
    let bookId: String

    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bottomChromeHeight) private var bottomChromeHeight

    @State private var tab: BookDetailTab = .chapters
    @State private var chapters: [MediaItem] = []
    @State private var chaptersLoading = false
    @State private var chapterError: String?
    @State private var sortDescending = false
    @State private var collapsed = false
    @State private var showRescrapeAlert = false
    @State private var rescrapeQuery = ""
    @State private var resumePosition: BookResumePosition?
    @State private var customCoverBook: Book?
    @State private var showManualScrape = false
    /// 刚打开定位 / 点击「定位上次」时短暂强调脉冲的行（约 1.8s 后淡回常驻高亮）
    @State private var highlightedChapterKey: String?
    /// 文件页实时目录列表（书没有 volumeDirs 或卷未收录时兜底展示点得开的子目录）
    @State private var fileLiveDirs: [MediaItem] = []
    @State private var fileLiveLoading = false
    @State private var fileLiveError: String?
    @State private var pageSafeBottom: CGFloat = 0

    /// 不直接观察播放器：避免 0.5s `state.pos` 刷新重算整页；播放状态交给轻量行视图 / 主按钮子视图观察。
    private var player: AudioPlayerController { env.player }

    var body: some View {
        let p = Theme.palette(scheme)
        ZStack {
            Theme.pageBackground(p).ignoresSafeArea()
            if let book = store.book(id: bookId) {
                ScrollViewReader { proxy in
                    content(book, p, proxy: proxy)
                        .task(id: bookId) {
                            await reloadChapters(forceRefresh: false)
                            await MainActor.run {
                                focusResumeOnOpen(proxy)
                            }
                        }
                        .sheet(item: $customCoverBook) { target in
                            CustomCoverSheet(book: target)
                                .environmentObject(env)
                        }
                }
            } else {
                missingView(p)
            }
        }
        .padding(.bottom, bottomChromeExtra(chrome: bottomChromeHeight, safeBottom: pageSafeBottom))
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: PageSafeBottomPreferenceKey.self, value: geo.safeAreaInsets.bottom)
            }
        )
        .onPreferenceChange(PageSafeBottomPreferenceKey.self) { pageSafeBottom = $0 }
        .background(SwipeBackEnabler(enabled: true))
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showManualScrape) {
            ManualScrapeSheet(bookId: bookId)
                .environmentObject(env)
                .environmentObject(store)
        }
        .alert("改名重刮", isPresented: $showRescrapeAlert) {
            TextField("书名", text: $rescrapeQuery)
            Button("取消", role: .cancel) {}
            Button("重刮") {
                let query = rescrapeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else { return }
                env.library.rescrape(bookId: bookId, query: query)
                env.toasts.show("正在按「\(query)」重新刮削…")
            }
        } message: {
            Text("输入要搜索的书名（默认当前书名）；手动改名后会锁定封面 / 书名，不被自动扫描覆盖")
        }
    }

    private func content(_ book: Book, _ p: ThemePalette, proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            // 顶部返回 / 重刮 / 更多固定在 ScrollView 之外，滚动任意深度都不随内容翻走
            topBar(book, p)
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 10)
                .background(p.bg)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(p.line.opacity(0.7)).frame(height: 1)
                }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    coverSection(book, p)
                    tabSwitcher(p)
                    tabContent(book, p, proxy: proxy)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .refreshable {
                await reloadChapters(forceRefresh: true)
            }
        }
    }

    // MARK: - 顶部导航

    private func topBar(_ book: Book, _ p: ThemePalette) -> some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.text)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(p.card))
                    .overlay(Circle().strokeBorder(p.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            Spacer(minLength: 0)

            HStack(spacing: 0) {
                Button {
                    env.library.rescrape(bookId: book.id)
                    env.toasts.show("正在重新刮削《\(book.displayTitle)》…")
                } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.text)
                        .frame(width: 42, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重新刮削")

                Menu {
                    Button {
                        showManualScrape = true
                    } label: {
                        Label("手动刮削", systemImage: "magnifyingglass")
                    }
                    Button {
                        customCoverBook = book
                    } label: {
                        Label("自定义封面", systemImage: "photo")
                    }
                    Button {
                        beginRename(book)
                    } label: {
                        Label("改名重刮", systemImage: "pencil")
                    }
                    if store.manualMerge(bookId: book.id) != nil {
                        Button {
                            if env.library.splitManualMerge(bookId: book.id) {
                                env.toasts.show("已拆分为独立目录")
                            }
                        } label: {
                            Label("拆分合并", systemImage: "rectangle.split.2x1")
                        }
                    }
                    Button {
                        openBrowse(book)
                    } label: {
                        Label("打开网盘目录", systemImage: "folder")
                    }
                    Divider()
                    Button(role: .destructive) {
                        removeBook(book)
                    } label: {
                        Label("移出书架", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.text)
                        .frame(width: 42, height: 38)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("更多")
            }
            .background(Capsule().fill(p.card))
            .overlay(Capsule().strokeBorder(p.line, lineWidth: 1))
        }
    }

    // MARK: - 封面 / 标题 / 播放

    private func coverSection(_ book: Book, _ p: ThemePalette) -> some View {
        VStack(spacing: 12) {
            Button {
                customCoverBook = book
            } label: {
                BookCoverView(
                    title: book.displayTitle,
                    coverURL: book.coverURL.isEmpty ? nil : book.coverURL,
                    cornerRadius: 22,
                    coverAspectRatio: 1
                )
                .frame(width: 188, height: 188)
                .shadow(color: p.shadowBook, radius: 22, x: 0, y: 12)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(p.line, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("自定义封面")

            VStack(spacing: 5) {
                Text(book.displayTitle)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(p.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if !subtitleLine(book).isEmpty {
                    Text(subtitleLine(book))
                        .font(.system(size: 12.5))
                        .foregroundStyle(p.text3)
                        .lineLimit(1)
                }
            }

            BookPrimaryPlayButton(
                book: book,
                fallbackTitle: primaryFallbackTitle(book),
                palette: p
            ) {
                primaryAction(book)
            }

            Divider().overlay(p.line)
        }
    }

    private func subtitleLine(_ book: Book) -> String {
        var parts: [String] = []
        if !book.author.isEmpty { parts.append(book.author) }
        if !book.narrator.isEmpty { parts.append("演播 \(book.narrator)") }
        if let category = book.category, !category.isEmpty { parts.append(category) }
        return parts.joined(separator: " · ")
    }

    private func isCurrentBook(_ book: Book) -> Bool {
        guard player.currentSource?.id == book.sourceId else { return false }
        if player.folderName == book.folderName || player.folderName == book.displayTitle { return true }
        if let volumes = book.volumeDirs, volumes.contains(where: { $0.dirId == player.currentDirId }) { return true }
        return player.currentDirId == book.dirId
    }

    private func primaryFallbackTitle(_ book: Book) -> String {
        if let pos = resumePosition, !isCurrentBook(book) {
            return "继续播放 · 第 \(pos.index + 1) 集"
        }
        if !isCurrentBook(book), store.queue?.srcId == book.sourceId, !chapters.isEmpty {
            return "继续播放"
        }
        return "播放"
    }

    // MARK: - 药丸分段控件

    private func tabSwitcher(_ p: ThemePalette) -> some View {
        HStack(spacing: 4) {
            ForEach(BookDetailTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                } label: {
                    Text(item.title)
                        .font(.system(size: 13, weight: tab == item ? .semibold : .medium))
                        .foregroundStyle(tab == item ? p.text : p.text2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            Group {
                                if tab == item {
                                    Capsule().fill(p.card)
                                        .shadow(color: p.shadowSoft, radius: 3, x: 0, y: 1)
                                } else {
                                    Capsule().fill(Color.clear)
                                }
                            }
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(p.bgSoft))
        .overlay(Capsule().strokeBorder(p.line.opacity(0.7), lineWidth: 1))
    }

    @ViewBuilder
    private func tabContent(_ book: Book, _ p: ThemePalette, proxy: ScrollViewProxy) -> some View {
        switch tab {
        case .chapters:
            chaptersTab(book, p, proxy: proxy)
        case .files:
            filesTab(book, p)
        }
    }

    // MARK: - 章节

    private var orderedChapters: [MediaItem] {
        sortDescending ? Array(chapters.reversed()) : chapters
    }

    private func displayIndex(forChapter index: Int, total: Int) -> Int {
        sortDescending ? (total - 1 - index) : index
    }

    private func chapterIndex(forDisplay display: Int, total: Int) -> Int {
        sortDescending ? (total - 1 - display) : display
    }

    private func chaptersTab(_ book: Book, _ p: ThemePalette, proxy: ScrollViewProxy) -> some View {
        let total = chapters.count
        let visibleCount = collapsed ? min(6, total) : total
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("章节 (\(total))")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(p.text)
                if chaptersLoading {
                    ProgressView().scaleEffect(0.6)
                }
                Spacer(minLength: 0)

                if resumePosition != nil, total > 0 {
                    Button {
                        focusResumeManual(proxy)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.to.line")
                                .font(.system(size: 10, weight: .bold))
                            Text("定位上次")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(p.accentTint))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("定位上次听到")
                }

                Button {
                    Task { await reloadChapters(forceRefresh: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(p.text2)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(p.card))
                        .overlay(Circle().strokeBorder(p.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("刷新章节")

                Button {
                    sortDescending.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(sortDescending ? "倒序" : "正序")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.text2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(p.card))
                    .overlay(Capsule().strokeBorder(p.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换正序 / 倒序")

                Button {
                    collapsed.toggle()
                } label: {
                    Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(p.text2)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(p.card))
                        .overlay(Circle().strokeBorder(p.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(collapsed ? "展开章节" : "折叠章节")
            }

            if chaptersLoading && chapters.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 26)
            } else if chapters.isEmpty {
                Text(chapterError ?? "这个目录里还没有读到音频")
                    .font(.system(size: 13))
                    .foregroundStyle(p.text2)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 26)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(0..<visibleCount, id: \.self) { display in
                        let chapterIdx = chapterIndex(forDisplay: display, total: total)
                        let item = chapters[chapterIdx]
                        ChapterRowView(
                            sourceId: book.sourceId,
                            number: chapterIdx + 1,
                            item: item,
                            subtitle: chapterSub(item, book: book),
                            isLastPlayed: isLastPlayed(item),
                            isResume: isResumeRow(item),
                            isPulsing: highlightedChapterKey == rowKey(item),
                            palette: p
                        ) {
                            playChapter(item, book: book)
                        }
                        .id(scrollId(display: display))
                        if display < visibleCount - 1 {
                            Divider().overlay(p.line).padding(.leading, 52)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
                .clipShape(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                // 投影下沉到静态背景层（不随 LazyVStack 行内容合成），避免深层定位时整块重绘
                .background(
                    RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous)
                        .fill(p.card)
                        .shadow(color: p.shadowSoft, radius: 10, x: 0, y: 4)
                )

                if collapsed && total > visibleCount {
                    Button {
                        collapsed = false
                    } label: {
                        Text("展开全部 \(total) 集")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(p.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(p.accentTint))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func scrollId(display: Int) -> String {
        "chapter-\(display)"
    }

    private func chapterSub(_ item: MediaItem, book: Book) -> String {
        if let progress = store.progress(srcId: book.sourceId, itemId: item.id) {
            if progress.finished == true { return "已听完" }
            if progress.t > 0 { return "已听 \(TSFormat.mmss(progress.t))" }
        }
        if let volume = volumeName(for: item, in: book) {
            return volume
        }
        if item.size > 0 { return TSFormat.bytes(item.size) }
        return item.ext.isEmpty ? "音频" : item.ext.uppercased()
    }

    private func isLastPlayed(_ item: MediaItem) -> Bool {
        guard let pos = resumePosition, !pos.isCurrentlyPlaying else { return false }
        return pos.item.id == item.id && pos.item.name == item.name
    }

    private func rowKey(_ item: MediaItem) -> String {
        "\(item.id)|\(item.name)"
    }

    /// 上次听到 / 正在播放：常驻浅强调底色 + 左侧强调条（包含 isCurrentlyPlaying 的情况）。
    private func isResumeRow(_ item: MediaItem) -> Bool {
        guard let pos = resumePosition else { return false }
        return pos.item.id == item.id && pos.item.name == item.name
    }

    private func volumeName(for item: MediaItem, in book: Book) -> String? {
        guard let volumes = book.volumeDirs, !volumes.isEmpty else { return nil }
        let path = item.path
        guard !path.isEmpty else { return nil }
        for volume in volumes where !volume.dirPath.isEmpty {
            if path == volume.dirPath || path.hasPrefix(volume.dirPath + "/") {
                return volume.name
            }
        }
        return nil
    }

    // MARK: - 文件

    private struct FileDirEntry: Identifiable {
        let id: String
        let name: String
        let dirId: String
        let dirPath: String
        let detail: String
    }

    /// 卷行 + 实时子目录行合并去重（卷优先）。
    private func fileDirEntries(_ book: Book) -> [FileDirEntry] {
        var seen = Set<String>()
        var rows: [FileDirEntry] = []
        func norm(_ dirId: String) -> String {
            LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(dirId, sourceId: book.sourceId))
        }
        if let volumes = book.volumeDirs {
            for (idx, v) in volumes.enumerated() {
                let key = norm(v.dirId)
                guard seen.insert(key).inserted else { continue }
                let path = v.dirPath.isEmpty
                    ? LibraryScanner.childDirPath(parent: book.dirPath, childName: v.name)
                    : v.dirPath
                rows.append(FileDirEntry(
                    id: "v|\(idx)|\(key)",
                    name: v.name,
                    dirId: v.dirId,
                    dirPath: path,
                    detail: "\(path) · \(v.trackCount) 集"
                ))
            }
        }
        let live = MediaSorter.browseSort(fileLiveDirs.filter {
            $0.dir && !LibraryScanner.isJunkDirectory($0.name) && !LibraryScanner.isAuxiliaryDirectoryName($0.name)
        })
        for item in live {
            let raw = LibraryScanner.childDirId(item)
            let key = norm(raw)
            guard seen.insert(key).inserted else { continue }
            let path = item.path.isEmpty
                ? LibraryScanner.childDirPath(parent: book.dirPath, childName: item.name)
                : item.path
            rows.append(FileDirEntry(
                id: "l|\(key)",
                name: item.name,
                dirId: raw,
                dirPath: path,
                detail: path
            ))
        }
        return rows
    }

    private func loadFileLiveDirs(_ book: Book) async {
        fileLiveError = nil
        if book.dirId.hasPrefix("merge-") {
            fileLiveDirs = []
            fileLiveLoading = false
            return
        }
        guard let source = store.source(id: book.sourceId) else {
            fileLiveDirs = []
            fileLiveLoading = false
            return
        }
        fileLiveLoading = true
        let dirId = book.dirId == source.id ? "" : book.dirId
        do {
            let result = try await env.resolver.listAll(source: source, dirId: dirId)
            guard !Task.isCancelled else { return }
            let dirs = result.items.filter {
                $0.dir && !LibraryScanner.isJunkDirectory($0.name) && !LibraryScanner.isAuxiliaryDirectoryName($0.name)
            }
            fileLiveDirs = dirs
            fileLiveError = nil
            env.log.append("book.files liveDirs=\(dirs.count) book=\(book.id) dir=\(dirId)")
        } catch {
            guard !Task.isCancelled else { return }
            fileLiveDirs = []
            fileLiveError = error.localizedDescription
            env.log.append("book.files failed book=\(book.id) dir=\(dirId) error=\(error.localizedDescription)")
        }
        fileLiveLoading = false
    }

    private func filesTab(_ book: Book, _ p: ThemePalette) -> some View {
        let rows = fileDirEntries(book)
        let isMerge = book.dirId.hasPrefix("merge-")
        return VStack(alignment: .leading, spacing: 10) {
            Text("目录结构")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(p.text3)

            VStack(spacing: 0) {
                fileRow(
                    icon: "folder.fill",
                    title: book.folderName.isEmpty ? book.displayTitle : book.folderName,
                    detail: "\(book.dirPath.isEmpty ? "书库目录" : book.dirPath) · \(book.trackCount) 集",
                    p: p
                )
                if fileLiveLoading && rows.isEmpty && !isMerge {
                    Divider().overlay(p.line).padding(.leading, 40)
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.7)
                        Text("正在读取子目录…")
                            .font(.system(size: 12))
                            .foregroundStyle(p.text3)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                ForEach(rows) { entry in
                    Divider().overlay(p.line).padding(.leading, 40)
                    Button {
                        openBrowseDir(book, dirId: entry.dirId, dirPath: entry.dirPath, name: entry.name)
                    } label: {
                        fileRow(
                            icon: "folder",
                            title: entry.name,
                            detail: entry.detail,
                            p: p,
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("在网盘浏览页打开 \(entry.name)")
                }
                if !fileLiveLoading && !isMerge {
                    if let fileLiveError {
                        Divider().overlay(p.line).padding(.leading, 40)
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 11))
                                .foregroundStyle(p.err)
                            Text("读取子目录失败：\(fileLiveError)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.err)
                                .lineLimit(2)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    } else if rows.isEmpty {
                        Divider().overlay(p.line).padding(.leading, 40)
                        HStack(spacing: 8) {
                            Image(systemName: "tray")
                                .font(.system(size: 11))
                                .foregroundStyle(p.text3)
                            Text("这个目录里没有子目录")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.text3)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))

            Button {
                openBrowse(book)
            } label: {
                Label("打开网盘浏览", systemImage: "folder")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Capsule().fill(p.accent))
            }
            .buttonStyle(.plain)
        }
        .task(id: "\(book.id)|\(book.dirId)") {
            await loadFileLiveDirs(book)
        }
    }

    private func fileRow(icon: String, title: String, detail: String, p: ThemePalette, showsChevron: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(p.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(p.text3)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.text3)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func openBrowseDir(_ book: Book, dirId rawDirId: String, dirPath: String, name: String) {
        let dirId = rawDirId == book.sourceId ? "" : rawDirId
        router.openBrowse(BrowseSeed(
            srcId: book.sourceId,
            dirId: dirId,
            dirPath: dirPath,
            folder: name,
            rootless: true
        ))
    }

    /// 文件页卷目录行 → 打开网盘浏览到该卷目录（含 0 集的空卷，便于确认目录内容 / 手动处理）。
    private func openBrowseVolume(_ book: Book, volume: BookVolume) {
        openBrowseDir(book, dirId: volume.dirId, dirPath: volume.dirPath, name: volume.name)
    }

    // MARK: - 章节加载（缓存秒开 + SWR）

    private func reloadChapters(forceRefresh: Bool) async {
        guard let book = store.book(id: bookId) else {
            chapters = []
            resumePosition = nil
            chaptersLoading = false
            return
        }
        guard let source = store.source(id: book.sourceId) else {
            chapters = []
            resumePosition = nil
            chapterError = "这个来源已被删除"
            chaptersLoading = false
            return
        }
        // 1) 缓存优先：读盘 + JSON 解码放到主线程外，避免进详情页瞬间卡顿
        if !forceRefresh {
            let cache = env.chapterCache
            let bid = bookId
            let cached = await Task.detached(priority: .userInitiated) { cache.load(bookId: bid) }.value
            guard !Task.isCancelled, store.book(id: bookId)?.id == book.id else { return }
            if let cached {
                chapters = cached.items
                chaptersLoading = false
                chapterError = nil
                refreshResumePosition()
                if cached.fresh { return }
                // 超过 10 分钟新鲜期：先展示旧缓存，再后台静默拉取（SWR）
                await fetchChapters(book: book, source: source, silent: true)
                return
            }
        }
        // 2) 无缓存 / 手动刷新：正常拉取
        chapterError = nil
        await fetchChapters(book: book, source: source, silent: false)
    }

    private func fetchChapters(book: Book, source: Source, silent: Bool) async {
        if !silent { chaptersLoading = true }
        do {
            let items = try await env.resolver.audioItems(forBook: book, source: source)
            guard !Task.isCancelled, store.book(id: bookId)?.id == book.id else { return }
            let cache = env.chapterCache
            let bid = book.id
            let itemsToCache = items
            // JSON 编码 + 原子写盘放主线程外（与 LibraryService.mergeFolders 一致）
            Task.detached(priority: .utility) {
                cache.save(bookId: bid, items: itemsToCache)
            }
            chapterError = nil
            if items != chapters {
                chapters = items
                refreshResumePosition()
            }
            env.log.append("book.audio id=\(book.id) volumes=\(book.volumeDirs?.count ?? 0) items=\(items.count)")
        } catch {
            guard !Task.isCancelled else { return }
            env.log.append("book.audio failed id=\(book.id) volumes=\(book.volumeDirs?.count ?? 0) error=\(error.localizedDescription)")
            if chapters.isEmpty {
                chapterError = error.localizedDescription
            }
        }
        chaptersLoading = false
    }

    private func refreshResumePosition() {
        guard let book = store.book(id: bookId), !chapters.isEmpty else {
            resumePosition = nil
            return
        }
        let context = BookResumeLocator.PlaybackContext(
            sourceId: player.currentSource?.id,
            dirId: player.currentDirId,
            folderName: player.folderName,
            queue: player.queue,
            queueIndex: player.queueIndex
        )
        resumePosition = BookResumeLocator.locate(
            book: book,
            items: chapters,
            queue: store.queue,
            recent: store.recent,
            pos: store.pos,
            context: context
        )
    }

    /// 进入详情时自动定位：仅目标在列表前 60 行时等一帧后无动画单次滚动；
    /// 更深的集只脉冲高亮不滚动，避免 1600+ 行 LazyVStack 深层定位造成进入卡顿。
    /// `resumePosition` 已由 `reloadChapters` / `fetchChapters` 在章节赋值后刷新，这里直接读取。
    private func focusResumeOnOpen(_ proxy: ScrollViewProxy) {
        guard tab == .chapters, let pos = resumePosition, !chapters.isEmpty else { return }
        let total = chapters.count
        guard pos.index >= 0, pos.index < total else { return }
        let display = displayIndex(forChapter: pos.index, total: total)
        let id = scrollId(display: display)
        let pulseKey = rowKey(pos.item)
        highlightedChapterKey = pulseKey
        if display < 60 {
            if collapsed && display >= 6 {
                collapsed = false
            }
            // 章节刚赋值，等一帧布局后单次无动画定位（仅浅层，避免大列表深层布局）
            DispatchQueue.main.async {
                proxy.scrollTo(id, anchor: .center)
            }
        }
        schedulePulseClear(pulseKey)
    }

    /// 「定位上次」按钮：总是单次无动画滚动到上次播放的一集（折叠时先展开再滚），并脉冲高亮。
    private func focusResumeManual(_ proxy: ScrollViewProxy) {
        guard tab == .chapters, let pos = resumePosition, !chapters.isEmpty else { return }
        let total = chapters.count
        guard pos.index >= 0, pos.index < total else { return }
        let display = displayIndex(forChapter: pos.index, total: total)
        let id = scrollId(display: display)
        let pulseKey = rowKey(pos.item)
        highlightedChapterKey = pulseKey
        if collapsed && display >= 6 {
            collapsed = false
            // 折叠展开后等一帧布局，再单次无动画定位
            DispatchQueue.main.async {
                proxy.scrollTo(id, anchor: .center)
            }
        } else {
            proxy.scrollTo(id, anchor: .center)
        }
        schedulePulseClear(pulseKey)
    }

    /// 命中行触发约 1.8s 脉冲高亮后淡回常驻高亮。
    private func schedulePulseClear(_ pulseKey: String) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard highlightedChapterKey == pulseKey else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                highlightedChapterKey = nil
            }
        }
    }

    // MARK: - 行为

    private func primaryAction(_ book: Book) {
        if isCurrentBook(book) && !player.queue.isEmpty {
            player.togglePlayPause()
            router.openPlayer()
            return
        }
        playFromStart(book)
    }

    private func playFromStart(_ book: Book) {
        guard let source = store.source(id: book.sourceId) else {
            env.toasts.show("这个来源已被删除")
            return
        }
        let folder = book.folderName.isEmpty ? book.displayTitle : book.folderName
        if !chapters.isEmpty {
            let idx = resumeTargetIndex(book, in: chapters)
            let item = chapters[idx]
            player.startQueue(
                items: chapters,
                index: idx,
                startItemId: item.id,
                source: source,
                folder: folder,
                dirId: book.dirId,
                dirPath: book.dirPath
            )
            router.openPlayer()
            return
        }
        Task {
            do {
                let queue = try await env.resolver.audioItems(forBook: book, source: source)
                guard !queue.isEmpty else {
                    env.toasts.show("这本书里还没有可播放的音频")
                    return
                }
                let idx = resumeTargetIndex(book, in: queue)
                let item = queue[idx]
                player.startQueue(
                    items: queue,
                    index: idx,
                    startItemId: item.id,
                    source: source,
                    folder: folder,
                    dirId: book.dirId,
                    dirPath: book.dirPath
                )
                router.openPlayer()
            } catch {
                env.toasts.show(error.localizedDescription)
            }
        }
    }

    private func playChapter(_ item: MediaItem, book: Book) {
        guard let source = store.source(id: book.sourceId) else {
            env.toasts.show("这个来源已被删除")
            return
        }
        let list = chapters.isEmpty ? [item] : chapters
        guard let idx = list.firstIndex(where: { $0.id == item.id && $0.name == item.name })
            ?? list.firstIndex(where: { $0.id == item.id }) else { return }
        let folder = book.folderName.isEmpty ? book.displayTitle : book.folderName
        player.startQueue(
            items: list,
            index: idx,
            startItemId: item.id,
            source: source,
            folder: folder,
            dirId: book.dirId,
            dirPath: book.dirPath
        )
        router.openPlayer()
    }

    /// 阶段 E：起播下标统一走 `BookResumeLocator`（正在播 → 队列快照 → 最近进度最新一条；已听完顺延下一集）。
    private func resumeTargetIndex(_ book: Book, in items: [MediaItem]) -> Int {
        guard !items.isEmpty else { return 0 }
        let context = BookResumeLocator.PlaybackContext(
            sourceId: player.currentSource?.id,
            dirId: player.currentDirId,
            folderName: player.folderName,
            queue: player.queue,
            queueIndex: player.queueIndex
        )
        if let pos = BookResumeLocator.locate(
            book: book,
            items: items,
            queue: store.queue,
            recent: store.recent,
            pos: store.pos,
            context: context
        ) {
            return max(0, min(items.count - 1, pos.index))
        }
        return 0
    }

    private func beginRename(_ book: Book) {
        rescrapeQuery = book.title.isEmpty ? book.displayTitle : book.title
        showRescrapeAlert = true
    }

    private func openBrowse(_ book: Book) {
        guard let source = store.source(id: book.sourceId) else { return }
        // 手动合并书的 dirId 是合成值（merge-…），不能直接传给夸克；打开首个卷目录兜底。
        if book.dirId.hasPrefix("merge-"), let first = book.volumeDirs?.first {
            let path = first.dirPath.isEmpty
                ? LibraryScanner.childDirPath(parent: book.dirPath, childName: first.name)
                : first.dirPath
            openBrowseDir(book, dirId: first.dirId, dirPath: path, name: first.name)
            return
        }
        let dirId = book.dirId == source.id ? "" : book.dirId
        openBrowseDir(
            book,
            dirId: dirId,
            dirPath: book.dirPath,
            name: book.folderName.isEmpty ? book.displayTitle : book.folderName
        )
    }

    private func removeBook(_ book: Book) {
        store.removeBook(id: book.id)
        env.toasts.show("已移出书架《\(book.displayTitle)》（不改动网盘文件）")
        dismiss()
    }

    private func missingView(_ p: ThemePalette) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical")
                .font(.system(size: 28))
                .foregroundStyle(p.text3)
            Text("这本书已不在书架")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(p.text)
            Button("返回") {
                dismiss()
            }
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(p.accent)
            .buttonStyle(.plain)
        }
    }
}

// MARK: - 主播放按钮（仅该子视图观察播放器：暂停/继续与 0.5s 进度刷新不重算整页章节列表）

@MainActor
private struct BookPrimaryPlayButton: View {
    let book: Book
    let fallbackTitle: String
    let palette: ThemePalette
    let onTap: () -> Void

    @EnvironmentObject private var player: AudioPlayerController

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(palette.text)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(Capsule().fill(palette.card))
            .overlay(Capsule().strokeBorder(palette.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var isCurrent: Bool {
        guard player.currentSource?.id == book.sourceId else { return false }
        if player.folderName == book.folderName || player.folderName == book.displayTitle { return true }
        if let volumes = book.volumeDirs, volumes.contains(where: { $0.dirId == player.currentDirId }) { return true }
        return player.currentDirId == book.dirId
    }

    private var title: String {
        if isCurrent {
            return player.state.playing ? "暂停" : "继续播放"
        }
        return fallbackTitle.isEmpty ? "播放" : fallbackTitle
    }

    private var icon: String {
        if isCurrent && player.state.playing { return "pause.fill" }
        return "play.fill"
    }
}

// MARK: - 轻量章节行（只有可见行观察播放器；编号/副标由父级预计算，无 O(N²) 查找）

@MainActor
private struct ChapterRowView: View {
    let sourceId: String
    let number: Int
    let item: MediaItem
    let subtitle: String
    let isLastPlayed: Bool
    let isResume: Bool
    let isPulsing: Bool
    let palette: ThemePalette
    let onTap: () -> Void

    @EnvironmentObject private var player: AudioPlayerController

    var body: some View {
        let playing = isPlaying
        let selected = isResume || playing
        Button(action: onTap) {
            HStack(spacing: 12) {
                Text("\(number)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(selected ? palette.onAccent : palette.text3)
                    .frame(width: 30, height: 26)
                    .background(Capsule().fill(selected ? palette.accent : palette.card2))
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.system(size: 14.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? palette.accent : palette.text)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                trailingAccessory(playing: playing)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(minHeight: 58)
            .background(
                Rectangle()
                    .fill(selected ? palette.accentTint2 : Color.clear)
            )
            .overlay(alignment: .leading) {
                if selected {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(palette.accent)
                        .frame(width: 4)
                        .padding(.vertical, 7)
                }
            }
            .overlay {
                Rectangle()
                    .strokeBorder(
                        palette.accent.opacity(isPulsing ? 1 : (selected ? 0.55 : 0)),
                        lineWidth: isPulsing ? 2 : 1.5
                    )
            }
            .shadow(color: isPulsing ? palette.accent.opacity(0.32) : .clear, radius: 8, x: 0, y: 0)
            .animation(.easeInOut(duration: 0.3), value: isPulsing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func trailingAccessory(playing: Bool) -> some View {
        if playing {
            EQBarsView(color: palette.accent)
        } else if isLastPlayed {
            Text("上次听到")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(palette.accentTint))
        } else {
            Image(systemName: "headphones")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.text3.opacity(0.55))
        }
    }

    private var isPlaying: Bool {
        guard player.currentSource?.id == sourceId else { return false }
        guard player.queueIndex >= 0, player.queueIndex < player.queue.count else { return false }
        let current = player.queue[player.queueIndex]
        return current.id == item.id && current.name == item.name
    }
}
