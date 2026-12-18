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

/// 阶段 C：书籍详情页（参照清爽玻璃态截图）。
/// 顶部返回 + 右药丸（重新刮削 / 更多）；居中大圆角方封 + 粗体书名 + 副标 + 全宽「播放 / 继续播放」；
/// 药丸分段（信息 | 章节 | 文件）：真实信息、合并分卷后的章节队列、网盘目录/分卷路径。
@MainActor
struct BookDetailView: View {
    let bookId: String

    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayerController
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

    var body: some View {
        let p = Theme.palette(scheme)
        ZStack {
            p.bg.ignoresSafeArea()
            if let book = store.book(id: bookId) {
                content(book, p)
            } else {
                missingView(p)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: bookId) {
            await reloadChapters()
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

    private func content(_ book: Book, _ p: ThemePalette) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                topBar(book, p)
                coverSection(book, p)
                tabSwitcher(p)
                tabContent(book, p)
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 140)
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

            Button {
                primaryAction(book)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: primaryIcon(book))
                        .font(.system(size: 13, weight: .bold))
                    Text(primaryTitle(book))
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(p.text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Capsule().fill(p.card))
                .overlay(Capsule().strokeBorder(p.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(primaryTitle(book))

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

    private func primaryIcon(_ book: Book) -> String {
        if isCurrentBook(book) && player.state.playing { return "pause.fill" }
        return "play.fill"
    }

    private func primaryTitle(_ book: Book) -> String {
        if isCurrentBook(book) {
            return player.state.playing ? "暂停" : "继续播放"
        }
        if let q = store.queue, q.srcId == book.sourceId, q.dirId == book.dirId, !q.items.isEmpty {
            return "继续播放"
        }
        return "播放"
    }

    private func isCurrentBook(_ book: Book) -> Bool {
        guard player.currentSource?.id == book.sourceId else { return false }
        if player.folderName == book.folderName || player.folderName == book.displayTitle { return true }
        if let volumes = book.volumeDirs, volumes.contains(where: { $0.dirId == player.currentDirId }) { return true }
        return player.currentDirId == book.dirId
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
    private func tabContent(_ book: Book, _ p: ThemePalette) -> some View {
        switch tab {
        case .info:
            infoTab(book, p)
        case .chapters:
            chaptersTab(book, p)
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

    private func chaptersTab(_ book: Book, _ p: ThemePalette) -> some View {
        let ordered = orderedChapters
        let visible = collapsed ? Array(ordered.prefix(6)) : ordered
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("章节 (\(chapters.count))")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(p.text)
                Spacer(minLength: 0)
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
                VStack(spacing: 0) {
                    ForEach(Array(visible.enumerated()), id: \.offset) { entry in
                        chapterRow(entry.element, book: book, p: p)
                        if entry.offset < visible.count - 1 {
                            Divider().overlay(p.line).padding(.leading, 44)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))

                if collapsed && chapters.count > visible.count {
                    Button {
                        collapsed = false
                    } label: {
                        Text("展开全部 \(chapters.count) 集")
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

    private func chapterRow(_ item: MediaItem, book: Book, p: ThemePalette) -> some View {
        let playing = isPlayingItem(item, book: book)
        let index = chapters.firstIndex(where: { $0.id == item.id && $0.name == item.name }) ?? 0
        return Button {
            playChapter(item, book: book)
        } label: {
            HStack(spacing: 12) {
                Text("\(index)")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(playing ? p.accent : p.text3)
                    .frame(width: 24, alignment: .trailing)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.system(size: 14.5, weight: playing ? .semibold : .medium))
                        .foregroundStyle(playing ? p.accent : p.text)
                        .lineLimit(1)
                    Text(chapterSub(item, book: book))
                        .font(.system(size: 11))
                        .foregroundStyle(p.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "headphones")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(playing ? p.accent : p.text3.opacity(0.55))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

    private func isPlayingItem(_ item: MediaItem, book: Book) -> Bool {
        guard player.currentSource?.id == book.sourceId else { return false }
        guard player.queueIndex >= 0, player.queueIndex < player.queue.count else { return false }
        let current = player.queue[player.queueIndex]
        return current.id == item.id && current.name == item.name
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

    // MARK: - 行为

    private func reloadChapters() async {
        guard let book = store.book(id: bookId) else {
            chapters = []
            return
        }
        await loadChapters(book: book)
    }

    private func loadChapters(book: Book) async {
        guard let source = store.source(id: book.sourceId) else {
            chapters = []
            chapterError = "这个来源已被删除"
            return
        }
        chaptersLoading = true
        chapterError = nil
        do {
            chapters = try await env.resolver.audioItems(forBook: book, source: source)
        } catch {
            chapters = []
            chapterError = error.localizedDescription
        }
        chaptersLoading = false
    }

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
            let idx = resumeIndex(book, in: chapters)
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
                let idx = resumeIndex(book, in: queue)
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

    private func resumeIndex(_ book: Book, in items: [MediaItem]) -> Int {
        guard !items.isEmpty else { return 0 }
        if let q = store.queue, q.srcId == book.sourceId, q.dirId == book.dirId,
           q.idx >= 0, q.idx < items.count {
            return q.idx
        }
        if let recent = store.recent.first(where: { $0.srcId == book.sourceId && $0.dirId == book.dirId }),
           let idx = items.firstIndex(where: { $0.id == recent.id || $0.name == recent.name }) {
            return idx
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
