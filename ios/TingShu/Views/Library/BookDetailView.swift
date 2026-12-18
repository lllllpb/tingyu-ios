import SwiftUI

private enum BookDetailTab: String, CaseIterable {
    case info
    case chapters
    case files

    var title: String {
        switch self {
        case .info: return "信息"
        case .chapters: return "章节"
        case .files: return "文件"
        }
    }
}

/// 书籍详情页（阶段 C 参照清爽玻璃态截图；阶段 E 增加章节缓存 SWR / 上次播放自动定位 / 自定义封面）。
/// 顶部返回 + 右药丸（重新刮削 / 更多）；居中大圆角方封（点击设自定义封面）+ 粗体书名 + 副标 + 全宽「继续播放 · 第 N 集」；
/// 药丸分段（信息 | 章节 | 文件）：章节列表 `LazyVStack` + 预计算编号，仅可见行观察播放器，避免 0.5s 进度刷新拖垮主线程。
@MainActor
struct BookDetailView: View {
    let bookId: String

    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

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
    /// 刚打开定位 / 点击「定位上次」时短暂强调脉冲的行（约 1.8s 后淡回常驻高亮）
    @State private var highlightedChapterKey: String?

    /// 不直接观察播放器：避免 0.5s `state.pos` 刷新重算整页；播放状态交给轻量行视图 / 主按钮子视图观察。
    private var player: AudioPlayerController { env.player }

    var body: some View {
        let p = Theme.palette(scheme)
        ZStack {
            p.bg.ignoresSafeArea()
            if let book = store.book(id: bookId) {
                ScrollViewReader { proxy in
                    content(book, p, proxy: proxy)
                        .task(id: bookId) {
                            await reloadChapters(forceRefresh: false)
                            await MainActor.run {
                                focusResume(proxy, animated: false)
                            }
                        }
                        .onChange(of: chapters.count) { _ in
                            refreshResumePosition()
                            focusResume(proxy, animated: true)
                        }
                        .onChange(of: sortDescending) { _ in
                            focusResume(proxy, animated: true)
                        }
                        .onChange(of: tab) { newValue in
                            if newValue == .chapters {
                                focusResume(proxy, animated: false)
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
        .toolbar(.hidden, for: .navigationBar)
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
                .padding(.bottom, 140)
                .onAppear { refreshResumePosition() }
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
                        customCoverBook = book
                    } label: {
                        Label("自定义封面", systemImage: "photo")
                    }
                    Button {
                        beginRename(book)
                    } label: {
                        Label("改名重刮", systemImage: "pencil")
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
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "photo")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.text)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(p.card))
                        .overlay(Circle().strokeBorder(p.line, lineWidth: 1))
                        .padding(8)
                }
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
        case .info:
            infoTab(book, p)
        case .chapters:
            chaptersTab(book, p, proxy: proxy)
        case .files:
            filesTab(book, p)
        }
    }

    // MARK: - 信息

    private func infoTab(_ book: Book, _ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("元数据来源")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.text3)
                Text(sourceDisplayName(book))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(p.accentTint))
                Spacer(minLength: 0)
            }

            VStack(spacing: 0) {
                infoRow("书名", book.displayTitle, p)
                if !book.author.isEmpty {
                    dividerRow(p)
                    infoRow("原著作者", book.author, p)
                }
                if !book.narrator.isEmpty {
                    dividerRow(p)
                    infoRow("演播 / 主播", book.narrator, p)
                }
                if let category = book.category, !category.isEmpty {
                    dividerRow(p)
                    infoRow("分类", category, p)
                }
                if let finished = book.isFinished {
                    dividerRow(p)
                    infoRow("状态", finished ? "已完结" : "连载中", p)
                }
                if let tags = book.tags, !tags.isEmpty {
                    dividerRow(p)
                    infoRow("标签", tags.joined(separator: " / "), p)
                }
                dividerRow(p)
                infoRow("集数", trackSummary(book), p)
            }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))

            if !book.desc.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("简介")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.text3)
                    Text(book.desc)
                        .font(.system(size: 13.5))
                        .foregroundStyle(p.text2)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            }

            Button {
                beginRename(book)
            } label: {
                Label("改名重刮", systemImage: "pencil")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(p.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(p.accentTint))
            }
            .buttonStyle(.plain)
        }
    }

    private func sourceDisplayName(_ book: Book) -> String {
        if let raw = book.metaSource, let source = CoverSource(rawValue: raw), source != .vector {
            return source.displayName
        }
        return book.coverSource.displayName
    }

    private func trackSummary(_ book: Book) -> String {
        if let volumes = book.volumeDirs, !volumes.isEmpty {
            return "共 \(book.trackCount) 集 · \(volumes.count) 卷"
        }
        return "共 \(book.trackCount) 集"
    }

    private func dividerRow(_ p: ThemePalette) -> some View {
        Divider().overlay(p.line).padding(.vertical, 1)
    }

    private func infoRow(_ title: String, _ value: String, _ p: ThemePalette) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(p.text3)
                .frame(width: 78, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(p.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 11)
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
                        focusResume(proxy, animated: true)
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
                            Divider().overlay(p.line).padding(.leading, 44)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))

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

    private func filesTab(_ book: Book, _ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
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
                if let volumes = book.volumeDirs, !volumes.isEmpty {
                    ForEach(Array(volumes.enumerated()), id: \.offset) { entry in
                        Divider().overlay(p.line).padding(.leading, 40)
                        fileRow(
                            icon: "folder",
                            title: entry.element.name,
                            detail: "\(entry.element.dirPath) · \(entry.element.trackCount) 集",
                            p: p
                        )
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
    }

    private func fileRow(icon: String, title: String, detail: String, p: ThemePalette) -> some View {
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
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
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
        // 1) 缓存优先：扫库/上次加载落盘的章节直接展示（0ms 秒开）
        if !forceRefresh, let cached = env.chapterCache.load(bookId: bookId) {
            chapters = cached.items
            chaptersLoading = false
            chapterError = nil
            refreshResumePosition()
            if cached.fresh { return }
            // 超过 10 分钟新鲜期：先展示旧缓存，再后台静默拉取（SWR）
            await fetchChapters(book: book, source: source, silent: true)
            return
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
            chapters = items
            chapterError = nil
            env.chapterCache.save(bookId: book.id, items: items)
            refreshResumePosition()
        } catch {
            guard !Task.isCancelled else { return }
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

    /// 自动滚动到上次播放 / 正在播放的一集（倒序、折叠时同样准确）：
    /// 大列表 LazyVStack 单次滚动容易落不准——先无动画跳到目标，约 120ms 后再带短动画校准居中；
    /// 同时给命中行触发约 1.8s 的强调脉冲高亮，随后淡回常驻高亮。
    private func focusResume(_ proxy: ScrollViewProxy, animated: Bool) {
        refreshResumePosition()
        guard tab == .chapters, let pos = resumePosition, !chapters.isEmpty else { return }
        let total = chapters.count
        guard pos.index >= 0, pos.index < total else { return }
        let display = displayIndex(forChapter: pos.index, total: total)
        if collapsed && display >= 6 {
            collapsed = false
        }
        let id = scrollId(display: display)
        let pulseKey = rowKey(pos.item)
        highlightedChapterKey = pulseKey
        Task { @MainActor in
            // 折叠展开需要一帧布局；第一跳无动画直接定位
            try? await Task.sleep(nanoseconds: 140_000_000)
            proxy.scrollTo(id, anchor: .center)
            if animated {
                try? await Task.sleep(nanoseconds: 120_000_000)
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if highlightedChapterKey == pulseKey {
                withAnimation(.easeInOut(duration: 0.45)) {
                    highlightedChapterKey = nil
                }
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
        let dirId = book.dirId == source.id ? "" : book.dirId
        router.openBrowse(BrowseSeed(
            srcId: book.sourceId,
            dirId: dirId,
            dirPath: book.dirPath,
            folder: book.folderName.isEmpty ? book.displayTitle : book.folderName
        ))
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
        Button(action: onTap) {
            HStack(spacing: 12) {
                Text("\(number)")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(playing || isResume ? palette.accent : palette.text3)
                    .frame(width: 24, alignment: .trailing)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.system(size: 14.5, weight: playing || isResume ? .semibold : .medium))
                        .foregroundStyle(playing ? palette.accent : palette.text)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if isLastPlayed {
                            Text("上次听到")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(palette.accentTint))
                        }
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(palette.text3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: isLastPlayed ? "bookmark.fill" : "headphones")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(playing || isLastPlayed || isResume ? palette.accent : palette.text3.opacity(0.55))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous)
                    .fill(rowFill)
            )
            .overlay(alignment: .leading) {
                if isResume {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(palette.accent)
                        .frame(width: 3)
                        .padding(.vertical, 8)
                }
            }
            .overlay {
                if isPulsing {
                    RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous)
                        .strokeBorder(palette.accent.opacity(0.65), lineWidth: 1.5)
                }
            }
            .animation(.easeInOut(duration: 0.35), value: isPulsing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var rowFill: Color {
        if isPulsing { return palette.accent.opacity(0.18) }
        if isResume { return palette.accentTint.opacity(0.55) }
        return Color.clear
    }

    private var isPlaying: Bool {
        guard player.currentSource?.id == sourceId else { return false }
        guard player.queueIndex >= 0, player.queueIndex < player.queue.count else { return false }
        let current = player.queue[player.queueIndex]
        return current.id == item.id && current.name == item.name
    }
}
