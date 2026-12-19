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

/// Tab 1「书架」：默认首屏。顶部标题 + 书籍数 + 搜索 + 刷新书库 + 主题切换；
/// 保留继续收听 Hero；主区域 3 列 LazyVGrid 一书一封（长按改名重刮/重新刮削/查看目录/移出书架）。
@MainActor
struct HomeView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var library: LibraryService
    @Environment(\.colorScheme) private var scheme
    @AppStorage("ts_theme") private var themeMode: String = "auto"

    @State private var search: String = ""
    @State private var resumeBusy = false
    @State private var rescrapeTarget: Book?
    @State private var rescrapeQuery: String = ""
    @State private var showRescrapeAlert = false
    @State private var customCoverBook: Book?
    @State private var selection = ShelfSelectionState()
    @State private var showRemoveConfirm = false
    @State private var showShelfMerge = false
    @State private var shelfMergePlan: ShelfMergePlan?

    var body: some View {
        let p = Theme.palette(scheme)
        let books = visibleBooks
        ZStack {
            Theme.pageBackground(p).ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    header(p)
                    searchBar(p)
                    if library.scanning || library.scraping {
                        progressCard(p)
                    }
                    if let info = continueInfo {
                        ContinueHero(info: info, palette: p, busy: resumeBusy) {
                            resume(info)
                        }
                    }
                    shelfSection(p, books: books)
                    Text("书库目录自动扫描 · 一书一封 · 夸克 / WebDAV / 本地文件夹")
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selection.isSelecting {
                selectionBar(p)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $customCoverBook) { target in
            CustomCoverSheet(book: target)
                .environmentObject(env)
        }
        .sheet(isPresented: $showShelfMerge, onDismiss: { shelfMergePlan = nil }) {
            if let plan = shelfMergePlan {
                FolderMergeSheet(
                    sourceId: plan.sourceId,
                    parentPath: plan.parentPath,
                    parentName: plan.parentName,
                    selections: plan.selections,
                    parentDirId: plan.parentDirId,
                    onMerged: { selection.exit() }
                )
                .environmentObject(env)
                .environmentObject(store)
            }
        }
        .alert("移出书架？", isPresented: $showRemoveConfirm) {
            Button("取消", role: .cancel) {}
            Button("移出", role: .destructive) { removeSelectedBooks() }
        } message: {
            Text("将选中的 \(selection.count) 本书移出书架，不改动网盘文件和书库目录。")
        }
        .alert("改名重刮", isPresented: $showRescrapeAlert) {
            TextField("书名", text: $rescrapeQuery)
            Button("取消", role: .cancel) { rescrapeTarget = nil }
            Button("重刮") {
                if let book = rescrapeTarget {
                    env.library.rescrape(bookId: book.id, query: rescrapeQuery)
                    env.toasts.show("正在按「\(rescrapeQuery)」重新刮削…")
                }
                rescrapeTarget = nil
            }
        } message: {
            Text("输入要搜索的书名（默认当前书名）；手动改名后会锁定封面/书名，不被自动扫描覆盖")
        }
    }

    // MARK: - 顶部

    private func header(_ p: ThemePalette) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("LISTENING ROOM")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.7)
                    .foregroundStyle(p.accent)
                Text("书架")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(p.text)
                Text("\(store.books.count) 本书 · \(store.sources.count) 个来源")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text3)
            }
            Spacer(minLength: 0)
            iconButton(systemName: selection.isSelecting ? "checkmark.circle.fill" : "checkmark.circle", palette: p, hint: selection.isSelecting ? "退出多选" : "多选书籍") {
                toggleSelectionMode()
            }
            iconButton(systemName: scheme == .dark ? "sun.max" : "moon", palette: p, hint: "切换深色模式") {
                themeMode = scheme == .dark ? "light" : "dark"
            }
            iconButton(systemName: "arrow.clockwise", palette: p, hint: "刷新书库") {
                refreshLibrary()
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

    private func searchBar(_ p: ThemePalette) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(p.text3)
            TextField("搜索书名 / 作者", text: $search)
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
    }

    private func refreshLibrary() {
        if library.isBusy {
            env.toasts.show("正在扫描 / 刮削中…")
            return
        }
        if store.libraryRoots.isEmpty {
            env.toasts.show("还没有书库目录，先去「书库」绑定一个目录")
            router.selectedTab = 1
            return
        }
        env.library.scanAll()
    }

    // MARK: - 扫描 / 刮削进度

    private func progressCard(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.8)
                Text(progressTitle)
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

    private var progressTitle: String {
        if library.scanning {
            let p = library.progress
            return "扫描中 \(p?.scannedDirs ?? 0) 个目录 · 已发现 \(p?.foundBooks ?? 0) 本"
        }
        if library.scraping {
            return "正在刮削 \(library.scrapeDone)/\(library.scrapeTotal)"
        }
        return ""
    }

    // MARK: - 继续收听

    private func albumTitle(_ meta: AlbumMeta?, fallback: String) -> String {
        if let title = meta?.title, !title.isEmpty { return title }
        return fallback
    }

    /// 阶段 B 起标题也以 Book 为准（书架刮削后的 displayTitle 与封面同步）；无记录回退 AlbumMeta / 目录名。
    private func continueTitle(srcId: String, dirId: String, meta: AlbumMeta?, fallback: String) -> String {
        var candidates = [dirId]
        let trimmed = dirId.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "0" || trimmed == "/" || trimmed == srcId {
            candidates.append(srcId)
        }
        for candidate in candidates {
            if let book = store.book(id: Book.makeId(sourceId: srcId, dirId: candidate)), !book.displayTitle.isEmpty {
                return book.displayTitle
            }
        }
        return albumTitle(meta, fallback: fallback)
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
                title: continueTitle(srcId: q.srcId, dirId: q.dirId, meta: meta, fallback: q.folder.isEmpty ? src.name : q.folder),
                cover: continueCover(srcId: q.srcId, dirId: q.dirId),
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
                title: continueTitle(srcId: r.srcId, dirId: dirId, meta: meta, fallback: r.folder ?? src.name),
                cover: continueCover(srcId: r.srcId, dirId: dirId),
                t: prog?.t ?? 0,
                d: prog?.d ?? 0,
                items: [],
                idx: 0
            )
        }
        return nil
    }

    /// 阶段 B 起封面/刮削结果以 Book 为准；旧数据或未迁移时回退 AlbumMeta。
    /// 根目录的 Book dirId 归一为 sourceId，因此 "0"/"/"/空 也补一次 sourceId 候选。
    private func continueCover(srcId: String, dirId: String) -> String? {
        var candidates = [dirId]
        let trimmed = dirId.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "0" || trimmed == "/" || trimmed == srcId {
            candidates.append(srcId)
        }
        for candidate in candidates {
            if let book = store.book(id: Book.makeId(sourceId: srcId, dirId: candidate)), !book.coverURL.isEmpty {
                return book.coverURL
            }
        }
        return store.albumMeta(srcId: srcId, folderId: dirId)?.cover
    }

    private func resumeVolumeBook(srcId: String, dirId: String) -> Book? {
        let trimmed = dirId.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates = [dirId]
        if trimmed.isEmpty || trimmed == "0" || trimmed == "/" { candidates.append(srcId) }
        for candidate in candidates {
            if let book = store.book(id: Book.makeId(sourceId: srcId, dirId: candidate)),
               let volumes = book.volumeDirs, !volumes.isEmpty {
                return book
            }
        }
        return store.books.first { book in
            guard book.sourceId == srcId, let volumes = book.volumeDirs else { return false }
            return volumes.contains { $0.dirId == dirId || $0.dirId == trimmed }
        }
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
                let volumeBook = resumeVolumeBook(srcId: info.srcId, dirId: info.dirId)
                let playable: [MediaItem]
                if let volumeBook {
                    playable = try await env.resolver.audioItems(forBook: volumeBook, source: src)
                } else {
                    let result = try await env.resolver.listAll(source: src, dirId: info.dirId)
                    playable = MediaSorter.audioList(result.items)
                }
                guard let idx = playable.firstIndex(where: { $0.id == info.itemId || $0.name == info.itemName }) else {
                    env.toasts.show("目录里没找到上次那一集")
                    return
                }
                let folder = volumeBook.map { $0.folderName.isEmpty ? $0.displayTitle : $0.folderName } ?? info.folder
                let dirId = volumeBook?.dirId ?? info.dirId
                let dirPath = volumeBook?.dirPath ?? info.dirPath
                player.startQueue(items: playable, index: idx, startItemId: info.itemId, source: src, folder: folder, dirId: dirId, dirPath: dirPath)
                router.openPlayer()
            } catch {
                env.toasts.show(error.localizedDescription)
            }
        }
    }

    // MARK: - 书架

    private var visibleBooks: [Book] {
        let all = store.books.sorted { lhs, rhs in
            let order = lhs.displayTitle.compare(rhs.displayTitle, options: [.numeric, .caseInsensitive], range: nil, locale: Locale(identifier: "zh-Hans-CN"))
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id < rhs.id
        }
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return all }
        return all.filter {
            $0.displayTitle.lowercased().contains(q)
                || $0.author.lowercased().contains(q)
                || $0.folderName.lowercased().contains(q)
        }
    }

    @ViewBuilder
    private func shelfSection(_ p: ThemePalette, books: [Book]) -> some View {
        if store.books.isEmpty {
            emptyShelf(p)
        } else if books.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 24))
                    .foregroundStyle(p.text3)
                Text("没有匹配「\(search)」的书")
                    .font(.system(size: 13))
                    .foregroundStyle(p.text2)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 30)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text("我的书架")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.4)
                    .foregroundStyle(p.text3)
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(shelfRows(books).enumerated()), id: \.offset) { entry in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(entry.element) { book in
                                    BookCard(
                                        book: book,
                                        subtitle: subtitle(for: book),
                                        progress: progressRatio(for: book),
                                        palette: p,
                                        selecting: selection.isSelecting,
                                        selected: selection.isSelected(book.id),
                                        onOpen: {
                                            if selection.isSelecting {
                                                selection.toggle(bookId: book.id)
                                            } else {
                                                openBook(book)
                                            }
                                        },
                                        onSelect: {
                                            if !selection.isSelecting { selection.enter() }
                                            selection.toggle(bookId: book.id)
                                        },
                                        onRenameRescrape: { beginRescrape(book) },
                                        onCustomCover: { customCoverBook = book },
                                        onRescrape: {
                                            env.library.rescrape(bookId: book.id)
                                            env.toasts.show("正在重新刮削《\(book.displayTitle)》…")
                                        },
                                        onRemove: { removeBook(book) }
                                    )
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                if entry.element.count < 3 {
                                    ForEach(0..<(3 - entry.element.count), id: \.self) { _ in
                                        Color.clear.frame(maxWidth: .infinity)
                                    }
                                }
                            }
                            shelfPlank(p)
                        }
                    }
                }
            }
        }
    }

    private func shelfRows(_ books: [Book]) -> [[Book]] {
        stride(from: 0, to: books.count, by: 3).map { start in
            Array(books[start..<min(start + 3, books.count)])
        }
    }

    private func shelfPlank(_ p: ThemePalette) -> some View {
        Capsule()
            .fill(LinearGradient(
                colors: [p.line.opacity(0), p.line2.opacity(0.55), p.line.opacity(0)],
                startPoint: .leading,
                endPoint: .trailing
            ))
            .frame(height: 4)
            .shadow(color: p.shadowSoft, radius: 2, x: 0, y: 1)
            .padding(.horizontal, 2)
    }

    private func emptyShelf(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(p.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("书架还是空的")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(p.text)
                    Text("去「书库」添加来源，进入目录后点「设为书库目录」")
                        .font(.system(size: 12))
                        .foregroundStyle(p.text2)
                }
            }
            Button {
                router.selectedTab = 1
            } label: {
                Label("去「书库」绑定目录", systemImage: "folder.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accent))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))
    }

    private func subtitle(for book: Book) -> String {
        var parts: [String] = []
        if !book.author.isEmpty { parts.append(book.author) }
        if !book.narrator.isEmpty { parts.append(book.narrator) }
        if book.trackCount > 0 { parts.append("\(book.trackCount) 集") }
        if parts.isEmpty {
            parts.append(store.source(id: book.sourceId)?.name ?? "已迁移")
        }
        return parts.joined(separator: " · ")
    }

    private func sameDir(_ a: String, _ b: String, sourceId: String) -> Bool {
        let x = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(a, sourceId: sourceId))
        let y = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(b, sourceId: sourceId))
        return x == y
    }

    /// 阶段 E：接入 `BookResumeLocator.matches` —— 兼容分卷 dirId / 专辑名，非当前队列书籍也能按最近进度显示。
    private func progressRatio(for book: Book) -> Double {
        if let q = store.queue, q.srcId == book.sourceId,
           BookResumeLocator.matches(book: book, srcId: q.srcId, dirId: q.dirId, folderName: q.folder),
           q.idx >= 0, q.idx < q.items.count {
            let item = q.items[q.idx]
            if let prog = store.progress(srcId: book.sourceId, itemId: item.id), prog.d > 0 {
                return min(1, max(0, prog.t / prog.d))
            }
        }
        let matched = store.recent.filter { entry in
            guard entry.srcId == book.sourceId else { return false }
            if BookResumeLocator.matches(book: book, srcId: entry.srcId, dirId: entry.dirId, folderName: entry.folder) {
                return true
            }
            return entry.folder == book.folderName || entry.folder == book.displayTitle
        }.sorted { $0.at > $1.at }
        for entry in matched {
            if let prog = store.progress(srcId: book.sourceId, itemId: entry.id), prog.d > 0 {
                return min(1, max(0, prog.t / prog.d))
            }
        }
        return 0
    }

    private func openBook(_ book: Book) {
        router.openBookDetail(book.id)
    }

    private func beginRescrape(_ book: Book) {
        rescrapeTarget = book
        rescrapeQuery = book.displayTitle
        showRescrapeAlert = true
    }

    private func removeBook(_ book: Book) {
        store.removeBook(id: book.id)
        env.toasts.show("已移出书架《\(book.displayTitle)》（不改动网盘文件）")
    }

    // MARK: - 书架多选

    private func toggleSelectionMode() {
        if selection.isSelecting {
            selection.exit()
        } else {
            selection.enter()
        }
    }

    private func scrapeSelected() {
        let books = selection.selectedBooks(in: store.books)
        guard !books.isEmpty else { return }
        for book in books {
            env.library.rescrape(bookId: book.id)
        }
        env.toasts.show("正在重新刮削 \(books.count) 本…")
        selection.exit()
    }

    private func removeSelectedBooks() {
        let count = selection.count
        let ids = selection.selectedIds
        guard !ids.isEmpty else { return }
        for id in ids { store.removeBook(id: id) }
        env.toasts.show("已移出书架 \(count) 本（不改动网盘文件）")
        selection.exit()
    }

    private func beginShelfMerge() {
        guard let plan = ShelfMergePlan.build(books: store.books, selectedIds: selection.selectedIds) else {
            env.toasts.show("请选择同一来源下至少 2 本可合并的书")
            return
        }
        shelfMergePlan = plan
        showShelfMerge = true
    }

    private func selectionBar(_ p: ThemePalette) -> some View {
        HStack(spacing: 8) {
            Text("已选 \(selection.count) 本")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(p.text2)
            Spacer(minLength: 0)
            selectionAction("刮削", icon: "sparkles", palette: p, enabled: selection.canScrape, primary: false) {
                scrapeSelected()
            }
            selectionAction("移出书架", icon: "trash", palette: p, enabled: selection.canRemove, primary: false) {
                showRemoveConfirm = true
            }
            selectionAction("合并刮削", icon: "rectangle.stack.badge.plus", palette: p, enabled: selection.canMerge, primary: true) {
                beginShelfMerge()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private func selectionAction(_ title: String, icon: String, palette p: ThemePalette, enabled: Bool, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(primary ? p.onAccent : p.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(primary ? p.accent : p.accentTint))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(title)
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

// MARK: - 书架卡片（一书一封）

@MainActor
private struct BookCard: View {
    let book: Book
    let subtitle: String
    let progress: Double
    let palette: ThemePalette
    let selecting: Bool
    let selected: Bool
    let onOpen: () -> Void
    let onSelect: () -> Void
    let onRenameRescrape: () -> Void
    let onCustomCover: () -> Void
    let onRescrape: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: onOpen) {
                BookCoverView(
                    title: book.displayTitle,
                    coverURL: book.coverURL.isEmpty ? nil : book.coverURL,
                    cornerRadius: 12,
                    coverAspectRatio: 2.0 / 3.0
                )
                .overlay(alignment: .leading) {
                    LinearGradient(
                        colors: [
                            Color.white.opacity(palette.scheme == .dark ? 0.16 : 0.28),
                            Color.white.opacity(0.02)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 7)
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .bottom) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.black.opacity(0.28)).frame(height: 3)
                            Capsule().fill(Color.white.opacity(0.92))
                                .frame(width: geo.size.width * CGFloat(min(1, max(0, progress))), height: 3)
                        }
                    }
                    .frame(height: 3)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                    .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: palette.shadowBook, radius: 12, x: 0, y: 8)
                .shadow(color: palette.shadowSoft, radius: 3, x: 0, y: 1)
            }
            .buttonStyle(.plain)
            .overlay(alignment: .topTrailing) {
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(selected ? palette.onAccent : palette.card)
                        .background(Circle().fill(selected ? palette.accent : Color.black.opacity(0.28)).frame(width: 22, height: 22))
                        .padding(5)
                }
            }
            Text(book.displayTitle)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(palette.text)
                .lineLimit(1)
                .padding(.top, 3)
            Text(subtitle)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.text3)
                .lineLimit(1)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.card))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(selected ? palette.accent : palette.line, lineWidth: selected ? 2 : 1)
        )
        .shadow(color: palette.shadowSoft, radius: 10, x: 0, y: 4)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                onSelect()
            } label: {
                Label("多选", systemImage: "checkmark.circle")
            }
            Button {
                onCustomCover()
            } label: {
                Label("自定义封面", systemImage: "photo")
            }
            Button {
                onRenameRescrape()
            } label: {
                Label("改名重刮", systemImage: "sparkles")
            }
            Button {
                onRescrape()
            } label: {
                Label("重新刮削", systemImage: "arrow.clockwise")
            }
            Button {
                onOpen()
            } label: {
                Label("查看目录", systemImage: "folder")
            }
            Button(role: .destructive) {
                onRemove()
            } label: {
                Label("移出书架", systemImage: "trash")
            }
        }
    }
}
