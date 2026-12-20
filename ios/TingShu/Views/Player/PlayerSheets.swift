import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum PlayerSheetKind: String, Identifiable {
    case chapters, ab, sleep, bookmarks, more, diagnostics, backup, cache

    var id: String { rawValue }
}

@MainActor
struct PlayerSheetHost: View {
    let kind: PlayerSheetKind

    var body: some View {
        switch kind {
        case .chapters: ChaptersSheet()
        case .ab: ABSheet()
        case .sleep: SleepSheet()
        case .bookmarks: BookmarksSheet()
        case .more: MoreSheet()
        case .diagnostics: DiagnosticsSheet()
        case .backup: BackupSheet()
        case .cache: CacheSheet()
        }
    }
}

@MainActor
struct PlaybackSheetHeader: View {
    let title: String
    let subtitle: String?
    let palette: ThemePalette
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(palette.text)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.text2)
                    .frame(width: 32, height: 32)
                    .glassSurface(.circle, palette: palette, scheme: palette.scheme, tint: 0.35, elevation: .chrome)
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 6)
    }
}

// MARK: - 选集

@MainActor
struct ChaptersSheet: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var search = ""

    private struct Row: Identifiable {
        let index: Int
        let item: MediaItem
        var id: Int { index }
    }

    var body: some View {
        let p = Theme.palette(scheme)
        let rows = filtered
        VStack(spacing: 0) {
            PlaybackSheetHeader(title: "选集", subtitle: subtitle, palette: p) { dismiss() }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.text3)
                TextField("搜索集名或集号", text: $search)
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

            HStack(spacing: 6) {
                ForEach(PlaylistSortMode.allCases) { mode in
                    sortButton(mode, p)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        if rows.isEmpty {
                            Text(search.isEmpty ? "队列是空的" : "没有匹配「\(search)」的集")
                                .font(.system(size: 13))
                                .foregroundStyle(p.text2)
                                .padding(.top, 40)
                        }
                        ForEach(rows) { row in
                            chapterRow(row.item, index: row.index, p)
                                .id(row.index)
                            Divider().overlay(p.line).padding(.leading, 16)
                        }
                    }
                    .padding(.bottom, 30)
                    .padding(.top, 6)
                }
                .onAppear {
                    guard player.queueIndex >= 0 else { return }
                    let target = player.queueIndex
                    DispatchQueue.main.async {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
                .onChange(of: player.queueIndex) { newIndex in
                    guard newIndex >= 0, search.isEmpty else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo(newIndex, anchor: .center)
                    }
                }
            }
        }
        .background(p.bg.ignoresSafeArea())
    }

    private func sortButton(_ mode: PlaylistSortMode, _ p: ThemePalette) -> some View {
        let active = player.queueSortMode == mode
        return Button {
            player.setQueueSortMode(mode)
        } label: {
            Text(mode.shortTitle)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(active ? p.accent : p.text2)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(active ? p.accentTint : p.card))
                .overlay(Capsule().strokeBorder(active ? p.accent.opacity(0.45) : p.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var subtitle: String {
        if player.queue.isEmpty { return "没有可选的集" }
        return "共 \(player.queue.count) 集 · 当前第 \(max(1, player.queueIndex + 1)) 集"
    }

    private var filtered: [Row] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out: [Row] = []
        for (idx, item) in player.queue.enumerated() {
            if q.isEmpty || item.name.lowercased().contains(q) {
                out.append(Row(index: idx, item: item))
            }
        }
        return out
    }

    private func chapterRow(_ item: MediaItem, index: Int, _ p: ThemePalette) -> some View {
        let current = index == player.queueIndex
        let prog = progressTitle(item)
        return Button {
            player.playIndex(index)
            dismiss()
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    if current {
                        EQBarsView(color: p.accent)
                    } else {
                        Text("\(index + 1)")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(p.text3)
                            .frame(width: 32, height: 26)
                            .background(Capsule().fill(p.card2))
                    }
                }
                .frame(width: 34, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 14.5, weight: current ? .semibold : .regular))
                        .foregroundStyle(current ? p.accent : p.text)
                        .lineLimit(1)
                    if !prog.isEmpty {
                        Text(prog)
                            .font(.system(size: 11))
                            .foregroundStyle(p.text3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if item.needsTranscode {
                    Text("扩展格式")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(p.text3)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(p.card2))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 54)
            .background(current ? p.accentTint2 : Color.clear)
            .overlay(alignment: .leading) {
                if current {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(p.accent)
                        .frame(width: 3)
                        .padding(.vertical, 9)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func progressTitle(_ item: MediaItem) -> String {
        guard let srcId = player.currentSource?.id else { return "" }
        let prog = store.progress(srcId: srcId, itemId: item.id)
        if let prog, prog.finished == true { return "已听完" }
        if let prog, prog.t > 0 { return "已听 \(TSFormat.mmss(prog.t))" }
        if item.size > 0 { return TSFormat.bytes(item.size) }
        return ""
    }
}

// MARK: - 片头片尾

@MainActor
struct ABSheet: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var clock: PlaybackClock
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var introText = "0"
    @State private var outroText = "0"
    @State private var loaded = false

    var body: some View {
        let p = Theme.palette(scheme)
        VStack(spacing: 0) {
            PlaybackSheetHeader(title: "片头片尾", subtitle: player.folderName.isEmpty ? "当前专辑" : player.folderName, palette: p) { dismiss() }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("对当前专辑生效（0–600 秒）。保存后立刻从片头重播当前集；播放到片尾区间会自动下一集。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(p.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("片头（秒）")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(p.text2)
                            TextField("0", text: $introText)
                                .keyboardType(.decimalPad)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(p.text)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                                .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("片尾（秒）")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(p.text2)
                            TextField("0", text: $outroText)
                                .keyboardType(.decimalPad)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(p.text)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                                .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                        }
                    }
                    HStack(spacing: 8) {
                        smallButton("片头 = 当前进度", p) {
                            introText = secondsText(clock.pos)
                        }
                        smallButton("片尾 = 剩余时长", p, disabled: PlaybackPolicy.outroRemain(dur: clock.dur, pos: clock.pos) == nil) {
                            if let remain = PlaybackPolicy.outroRemain(dur: clock.dur, pos: clock.pos), remain > 0 {
                                outroText = secondsText(remain)
                            }
                        }
                    }
                    Text("片尾秒数 = 距离结尾的时长（例如 15 表示最后 15 秒算片尾）。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.text3)
                    HStack(spacing: 10) {
                        Button {
                            introText = "0"
                            outroText = "0"
                        } label: {
                            Text("清除")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(p.text2)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                                .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        Button {
                            save()
                        } label: {
                            Text("保存并从头重播")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(p.onAccent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accent))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
                .padding(20)
            }
        }
        .background(p.bg.ignoresSafeArea())
        .onAppear {
            guard !loaded else { return }
            loaded = true
            let cfg = currentAB
            introText = secondsText(cfg.intro)
            outroText = secondsText(cfg.outro)
        }
    }

    private var currentAB: ABConfig {
        guard let src = player.currentSource else { return ABConfig() }
        return store.abConfig(srcId: src.id, folder: player.folderName)
    }

    private func smallButton(_ title: String, _ p: ThemePalette, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(disabled ? p.text3 : p.accent)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(Capsule().fill(disabled ? p.card : p.accentTint))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func secondsText(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.1f", rounded)
    }

    private func clampSeconds(_ text: String) -> Double {
        let normalized = text.replacingOccurrences(of: ",", with: ".")
        return max(0, min(600, Double(normalized) ?? 0))
    }

    private func save() {
        let intro = clampSeconds(introText)
        let outro = clampSeconds(outroText)
        player.updateABAndReplay(intro: intro, outro: outro)
        dismiss()
    }
}

// MARK: - 睡眠定时

@MainActor
struct SleepSheet: View {
    @EnvironmentObject private var player: AudioPlayerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private struct SleepOption: Identifiable {
        let label: String
        let minutes: Double
        var id: String { label }
    }

    private let options: [SleepOption] = [
        SleepOption(label: "10 分钟", minutes: 10),
        SleepOption(label: "20 分钟", minutes: 20),
        SleepOption(label: "30 分钟", minutes: 30),
        SleepOption(label: "45 分钟", minutes: 45),
        SleepOption(label: "60 分钟", minutes: 60)
    ]

    var body: some View {
        let p = Theme.palette(scheme)
        VStack(spacing: 0) {
            PlaybackSheetHeader(title: "睡眠定时", subtitle: "总时长 > 40 秒时最后 20 秒平滑淡出", palette: p) { dismiss() }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    SleepStatusBlock(sleepTimer: player.sleepTimer, palette: p) {
                        player.extendSleep()
                    }
                    ForEach(options) { option in
                        optionRow(option.label, p) {
                            player.applySleepTimer(minutes: option.minutes)
                            dismiss()
                        }
                    }
                    optionRow("播完本集停止", p) {
                        player.applySleepTimer(minutes: -1)
                        dismiss()
                    }
                    optionRow("不开启", p) {
                        player.cancelSleepTimer()
                        dismiss()
                    }
                }
                .padding(20)
            }
        }
        .background(p.bg.ignoresSafeArea())
    }

    private func optionRow(_ title: String, _ p: ThemePalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(p.text)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.text3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

@MainActor
struct SleepStatusBlock: View {
    @ObservedObject var sleepTimer: SleepTimerController
    let palette: ThemePalette
    let onExtend: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if sleepTimer.isActive {
                if sleepTimer.stopAfterEpisode {
                    Text("播完本集后停止")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(palette.text)
                    Text("当前集播完或触发片尾后暂停")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.text2)
                } else {
                    Text(TSFormat.mmss(sleepTimer.remaining))
                        .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.text)
                    Text("剩余 · 最后 \(Int(PlaybackPolicy.sleepFadeSeconds(totalSeconds: sleepTimer.total))) 秒淡出")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.text2)
                    Button(action: onExtend) {
                        Label("延长 10 分钟", systemImage: "plus.circle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(palette.accentTint))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("睡眠定时未开启")
                    .font(.system(size: 14))
                    .foregroundStyle(palette.text2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
    }
}

// MARK: - 书签

@MainActor
struct BookmarksSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var clock: PlaybackClock
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var note = ""

    var body: some View {
        let p = Theme.palette(scheme)
        let list = bookmarks
        VStack(spacing: 0) {
            PlaybackSheetHeader(title: "听屿书签", subtitle: player.folderName.isEmpty ? "当前专辑" : player.folderName, palette: p) { dismiss() }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    addBox(p)
                    if list.isEmpty {
                        Text("还没有书签。播放时在播放器点「书签」打开这里，记录精彩片段。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(p.text3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 6)
                    } else {
                        ForEach(list) { bm in
                            bookmarkRow(bm, p)
                        }
                    }
                }
                .padding(20)
            }
        }
        .background(p.bg.ignoresSafeArea())
    }

    private var bookmarks: [Bookmark] {
        guard let src = player.currentSource else { return [] }
        return store.bookmarks(srcId: src.id, folder: player.folderName)
    }

    private var canAdd: Bool {
        player.currentSource != nil && player.queueIndex >= 0 && player.queueIndex < player.queue.count
    }

    private func addBox(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("在当前进度 \(TSFormat.mmss(clock.pos)) 添加书签")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(p.text2)
            HStack(spacing: 8) {
                TextField("备注（可选）", text: $note)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .font(.system(size: 14))
                    .foregroundStyle(p.text)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(p.bgSoft))
                Button {
                    add()
                } label: {
                    Text("添加")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(p.onAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(p.accent))
                }
                .buttonStyle(.plain)
                .disabled(!canAdd)
                .opacity(canAdd ? 1 : 0.45)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
    }

    private func bookmarkRow(_ bm: Bookmark, _ p: ThemePalette) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                jump(bm)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(bm.itemName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                    Text("\(TSFormat.mmss(bm.t)) · \(bm.note.isEmpty ? "无备注" : bm.note)")
                        .font(.system(size: 12))
                        .foregroundStyle(p.text2)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                store.removeBookmark(id: bm.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.err)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除书签")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
    }

    private func add() {
        guard let src = player.currentSource, player.queueIndex >= 0, player.queueIndex < player.queue.count else {
            env.toasts.show("现在没有在播放的条目")
            return
        }
        let item = player.queue[player.queueIndex]
        let bm = Bookmark(
            id: Bookmark.newId(),
            srcId: src.id,
            folder: player.folderName,
            itemId: item.id,
            itemName: item.name,
            t: clock.pos,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            at: Date().timeIntervalSince1970 * 1000
        )
        store.addBookmark(bm)
        note = ""
        env.toasts.show("已添加书签 \(TSFormat.mmss(bm.t))")
    }

    private func jump(_ bm: Bookmark) {
        guard let idx = player.queue.firstIndex(where: { $0.id == bm.itemId || $0.name == bm.itemName }) else {
            env.toasts.show("这一集不在当前播放队列里")
            return
        }
        if idx == player.queueIndex {
            player.seek(to: bm.t)
        } else {
            player.playIndex(idx, seekTo: bm.t)
        }
        dismiss()
    }
}

// MARK: - 更多

@MainActor
struct MoreSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var sub: PlayerSheetKind?

    private let steps: [Double] = [5, 10, 15, 30, 45, 60]

    var body: some View {
        let p = Theme.palette(scheme)
        VStack(spacing: 0) {
            PlaybackSheetHeader(title: "更多", subtitle: queueSubtitle, palette: p) { dismiss() }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(spacing: 8) {
                        actionRow("片头片尾", "scissors", p, "保存后立刻从片头重播") { sub = .ab }
                        actionRow("选集", "list.bullet", p, "搜索并跳到某一集") { sub = .chapters }
                        actionRow("书签", "bookmark", p, "时间戳笔记，随时回跳") { sub = .bookmarks }
                        actionRow("从本集重新开始", "arrow.counterclockwise", p, "回到本集片头重播") {
                            player.playIndex(player.queueIndex, forceIntro: true)
                            dismiss()
                        }
                        actionRow("收起播放器", "chevron.down", p, "只收起播放器，回到上一页（书详情 / 浏览 / 首页）") {
                            dismiss()
                            router.closePlayer()
                        }
                    }
                    VStack(spacing: 8) {
                        actionRow("跳到末尾 60 秒", "forward.end", p, "验证片尾检测") {
                            player.jumpToNearEnd()
                            dismiss()
                        }
                        actionRow("诊断日志", "waveform.path.ecg", p, "250 行环形日志 + 一键复制") { sub = .diagnostics }
                        actionRow("一键备份 / 恢复", "square.and.arrow.up", p, "JSON 导出与导入，换签不丢") { sub = .backup }
                        actionRow("缓存管理", "internaldrive", p, "音频 24 · 封面 24 · 可清理") { sub = .cache }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("快退 / 快进步长")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.text2)
                        stepRow("快退", selected: store.settings.stepBack, p: p) { value in
                            store.updateSettings { $0.stepBack = value }
                            player.refreshRemoteSkipIntervals()
                        }
                        stepRow("快进", selected: store.settings.stepForward, p: p) { value in
                            store.updateSettings { $0.stepForward = value }
                            player.refreshRemoteSkipIntervals()
                        }
                        Text("同步到锁屏 / 耳机线控的快进快退按钮。")
                            .font(.system(size: 11))
                            .foregroundStyle(p.text3)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))

                    Text("\(AppInfo.versionLine) · 诊断 \(env.log.count) 行")
                        .font(.system(size: 11))
                        .foregroundStyle(p.text3)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 4)
                }
                .padding(20)
            }
        }
        .background(p.bg.ignoresSafeArea())
        .sheet(item: $sub) { kind in
            PlayerSheetHost(kind: kind)
                .environmentObject(env)
                .environmentObject(player)
                .environmentObject(player.clock)
                .environmentObject(store)
                .environmentObject(router)
                .environmentObject(env.covers)
        }
    }

    private var queueSubtitle: String {
        if player.queue.count > 0, player.queueIndex >= 0 {
            return "第 \(player.queueIndex + 1) / \(player.queue.count) 集 · \(player.folderName)"
        }
        return player.folderName.isEmpty ? AppInfo.versionLine : player.folderName
    }

    private func actionRow(_ title: String, _ icon: String, _ p: ThemePalette, _ detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(p.accent)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(p.accentTint))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(p.text)
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(p.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.text3)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func stepRow(_ title: String, selected: Double, p: ThemePalette, onSelect: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(p.text2)
                .frame(width: 30, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(steps, id: \.self) { value in
                        let active = abs(value - selected) < 0.01
                        Button {
                            onSelect(value)
                        } label: {
                            Text("\(Int(value))s")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(active ? p.onAccent : p.text2)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(active ? p.accent : p.bgSoft))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - 诊断日志

@MainActor
struct DiagnosticsSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    /// DiagnosticLog 不是 ObservableObject：清空后靠这个计数触发重绘
    @State private var logTick = 0

    var body: some View {
        let p = Theme.palette(scheme)
        let text = diagText
        VStack(spacing: 0) {
            PlaybackSheetHeader(title: "诊断日志", subtitle: AppInfo.versionLine, palette: p) { dismiss() }
            ScrollView(showsIndicators: false) {
                Text(text)
                    .id(logTick)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(p.text2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(16)
            }
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = text
                    env.toasts.show("已复制诊断信息")
                } label: {
                    Label("复制诊断", systemImage: "doc.on.doc")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.onAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accent))
                }
                .buttonStyle(.plain)
                Button {
                    env.log.clear()
                    logTick += 1
                } label: {
                    Text("清空日志")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.text2)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(p.bg.ignoresSafeArea(edges: .bottom))
        }
        .background(p.bg.ignoresSafeArea())
    }

    private var diagText: String {
        let st = player.stateSnapshot()
        var lines: [String] = []
        lines.append(AppInfo.versionLine)
        lines.append("title=\(st.title) sub=\(st.sub)")
        lines.append("playing=\(st.playing) prep=\(st.prep) ready=\(st.ready) buffering=\(player.isBuffering)")
        lines.append("pos=\(String(format: "%.1f", st.pos)) dur=\(String(format: "%.1f", st.dur)) bufMs=\(st.buf) speed=\(String(format: "%.2f", st.speed))")
        lines.append("outro=\(String(format: "%.1f", st.outro)) err=\(st.err)")
        if let src = player.currentSource {
            lines.append("source=\(src.name) (\(src.type.rawValue)) folder=\(player.folderName) dirId=\(player.currentDirId)")
        }
        lines.append("queue=\(player.queueIndex + 1)/\(player.queue.count) loop=\(store.settings.loop.rawValue)")
        let ab = currentAB
        lines.append("ab intro=\(ab.intro) outro=\(ab.outro) key=\(player.currentSource?.id ?? "")|\(player.folderName)")
        lines.append("sources=\(store.sources.count) progress=\(store.pos.count) bookmarks=\(store.bookmarks.count)")
        lines.append("--- log (\(env.log.count)) ---")
        lines.append(env.log.dump())
        return lines.joined(separator: "\n")
    }

    private var currentAB: ABConfig {
        guard let src = player.currentSource else { return ABConfig() }
        return store.abConfig(srcId: src.id, folder: player.folderName)
    }
}

// MARK: - 一键备份 / 恢复

@MainActor
struct BackupSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var includeSecrets = false
    @State private var exportedURL: URL?
    @State private var message: String?
    @State private var errorText: String?
    @State private var showImporter = false
    @State private var pending: BackupPayload?

    var body: some View {
        let p = Theme.palette(scheme)
        VStack(spacing: 0) {
            PlaybackSheetHeader(title: "一键备份 / 恢复", subtitle: "换签、重装不丢进度", palette: p) { dismiss() }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(isOn: $includeSecrets) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("包含 Cookie / 密码")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(p.text)
                            Text("关闭时只导出进度、来源地址、片头片尾、书签")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.text3)
                        }
                    }
                    .tint(p.accent)

                    Button {
                        exportBackup()
                    } label: {
                        Label("生成备份文件", systemImage: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(p.onAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accent))
                    }
                    .buttonStyle(.plain)

                    if let exportedURL {
                        ShareLink(item: exportedURL) {
                            Label("分享 / 存到「文件」", systemImage: "arrow.up.doc")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(p.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accentTint))
                        }
                        Text(exportedURL.lastPathComponent)
                            .font(.system(size: 11))
                            .foregroundStyle(p.text3)
                    }

                    Divider().overlay(p.line)

                    Button {
                        showImporter = true
                    } label: {
                        Label("从文件导入备份", systemImage: "tray.and.arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(p.text)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                            .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    if let pending {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("已读取备份：来源 \(pending.sources.count) · 进度 \(pending.pos.count) · 书签 \(pending.bookmarks.count) · 书库 \(pending.libraryRoots?.count ?? 0) · 书 \(pending.books?.count ?? 0)")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(p.text2)
                            HStack(spacing: 10) {
                                Button {
                                    applyImport(pending, mode: .merge)
                                } label: {
                                    Text("合并导入")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(p.onAccent)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accent))
                                }
                                .buttonStyle(.plain)
                                Button {
                                    applyImport(pending, mode: .replace)
                                } label: {
                                    Text("覆盖导入")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(p.err)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.err.opacity(0.4), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                    }

                    if let message {
                        Text(message)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(p.ok)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(p.err)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text("导出文件是 JSON：包含来源配置、进度（最多 400 条）、最近播放、设置、片头片尾、刮削记录、队列与书签。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
            }
        }
        .background(p.bg.ignoresSafeArea())
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType.json]) { result in
            handleImport(result)
        }
    }

    private func exportBackup() {
        errorText = nil
        message = nil
        do {
            let url = try env.backup.writeExportFile(includeSecrets: includeSecrets, directory: FileManager.default.temporaryDirectory)
            exportedURL = url
            message = "已生成 \(url.lastPathComponent)"
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        errorText = nil
        message = nil
        pending = nil
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            pending = try env.backup.decode(data)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func applyImport(_ payload: BackupPayload, mode: ImportMode) {
        errorText = nil
        let summary = store.applyBackup(payload, mode: mode)
        message = "已导入：来源 \(summary.sources) · 进度 \(summary.progressEntries) · 书签 \(summary.bookmarks)"
        pending = nil
        env.toasts.show("备份已导入")
    }
}

// MARK: - 缓存管理

@MainActor
struct CacheSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var sizes: (audio: Int64, covers: Int64) = (0, 0)
    @State private var cleared = false

    var body: some View {
        let p = Theme.palette(scheme)
        VStack(spacing: 0) {
            PlaybackSheetHeader(title: "缓存管理", subtitle: "音频 24 个 · 封面 200 张（LRU）", palette: p) { dismiss() }
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    statBox("音频缓存", TSFormat.bytes(sizes.audio), p)
                    statBox("封面缓存", TSFormat.bytes(sizes.covers), p)
                }
                Button {
                    clear()
                } label: {
                    Label("清理全部缓存", systemImage: "trash")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(p.onAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accent))
                }
                .buttonStyle(.plain)
                if cleared {
                    Text("已清理音频与封面缓存")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(p.ok)
                }
                Text("缓存文件按「标题|专辑」的 MD5 命名，与直链 URL 无关；清理后再次播放会重新下载。进度与书签不受影响。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(20)
        }
        .background(p.bg.ignoresSafeArea())
        .onAppear {
            sizes = env.cache.totalBytes()
        }
    }

    private func statBox(_ title: String, _ value: String, _ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(p.text3)
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(p.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
    }

    private func clear() {
        env.cache.clearAll()
        env.covers.clearMemory()
        sizes = env.cache.totalBytes()
        cleared = true
        env.log.append("已清理音频与封面缓存")
        env.toasts.show("缓存已清理")
    }
}
