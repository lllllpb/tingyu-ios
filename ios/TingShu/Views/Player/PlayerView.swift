import SwiftUI
import UIKit

/// 全屏播放器：封面、缓冲段进度条、倍速、睡眠倒计时 + 延长 10 分钟、书签、AirPlay、片头片尾/选集/更多弹层。
@MainActor
struct PlayerView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.colorScheme) private var scheme

    @State private var sheet: PlayerSheetKind?
    @State private var dragDownOffset: CGFloat = 0

    var body: some View {
        let p = Theme.palette(scheme)
        ZStack {
            Theme.pageBackground(p).ignoresSafeArea()
            VStack(spacing: 0) {
                topbar(p)
                    .contentShape(Rectangle())
                    .gesture(dismissDrag)
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        artSection(p)
                        trackSection(p)
                        PlayerProgressView(palette: p)
                        controlsSection(p)
                        pillsSection(p)
                        PlayerExtraRow(
                            sleepTimer: player.sleepTimer,
                            palette: p,
                            onBookmarks: { sheet = .bookmarks },
                            onSleep: { sheet = .sleep },
                            onExtend: { player.extendSleep() }
                        )
                        queueTip(p)
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 6)
                    .padding(.bottom, 34)
                }
            }
        }
        .offset(y: dragDownOffset)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $sheet) { kind in
            PlayerSheetHost(kind: kind)
                .environmentObject(env)
                .environmentObject(player)
                .environmentObject(player.clock)
                .environmentObject(store)
                .environmentObject(router)
                .environmentObject(env.covers)
        }
    }

    // MARK: - 顶部

    private func topbar(_ p: ThemePalette) -> some View {
        HStack(spacing: 8) {
            roundButton("chevron.down", p, "收起播放器") {
                router.closePlayer()
            }
            Spacer()
            Text("正在播放")
                .font(.system(size: 12, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(p.text2)
            Spacer()
            roundButton("ellipsis", p, "更多选项") {
                sheet = .more
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    private func roundButton(_ systemName: String, _ p: ThemePalette, _ hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(p.text)
                .frame(width: 38, height: 38)
                .glassSurface(.circle, palette: p, scheme: p.scheme, tint: 0.35, elevation: .chrome)
        }
        .buttonStyle(GlassPressStyle())
        .accessibilityLabel(hint)
    }

    // MARK: - 封面 / 标题

    private var currentCoverURL: String? {
        guard let src = player.currentSource else { return nil }
        var candidates = [player.currentDirId]
        let trimmed = player.currentDirId.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "0" || trimmed == "/" || trimmed == src.id {
            candidates.append(src.id)
        }
        for candidate in candidates {
            if let book = store.book(id: Book.makeId(sourceId: src.id, dirId: candidate)),
               !book.coverURL.isEmpty {
                return book.coverURL
            }
        }
        return store.albumMeta(srcId: src.id, folderId: player.currentDirId)?.cover
    }

    /// 当前书库条目的「作者 · 演播」副标（与封面同一查找路径；旧 AlbumMeta 兜底）。
    private var currentBookMeta: String? {
        guard let src = player.currentSource else { return nil }
        var candidates = [player.currentDirId]
        let trimmed = player.currentDirId.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "0" || trimmed == "/" || trimmed == src.id {
            candidates.append(src.id)
        }
        for candidate in candidates {
            if let book = store.book(id: Book.makeId(sourceId: src.id, dirId: candidate)) {
                var parts: [String] = []
                if !book.author.isEmpty { parts.append(book.author) }
                if !book.narrator.isEmpty { parts.append("演播 " + book.narrator) }
                if !parts.isEmpty { return parts.joined(separator: " · ") }
            }
        }
        if let meta = store.albumMeta(srcId: src.id, folderId: player.currentDirId) {
            var parts: [String] = []
            if !meta.author.isEmpty { parts.append(meta.author) }
            if !meta.narrator.isEmpty { parts.append("演播 " + meta.narrator) }
            if !parts.isEmpty { return parts.joined(separator: " · ") }
        }
        return nil
    }

    private func artSection(_ p: ThemePalette) -> some View {
        let title = player.state.title.isEmpty ? "未在播放" : player.state.title
        return BookCoverView(title: title, coverURL: currentCoverURL, cornerRadius: 20)
            .frame(maxWidth: 272)
            .padding(14)
            .glassSurface(.rounded(28), palette: p, scheme: p.scheme, tint: 0.30, elevation: .card)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .scaleEffect(player.state.playing ? 1.0 : 0.985)
            .animation(.easeInOut(duration: 0.4), value: player.state.playing)
    }

    private func trackSection(_ p: ThemePalette) -> some View {
        VStack(spacing: 6) {
            Text(player.state.title.isEmpty ? "未在播放" : player.state.title)
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(p.text)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
            Text(player.folderName.isEmpty ? "小小书房" : player.folderName)
                .font(.system(size: 13))
                .foregroundStyle(p.text2)
                .lineLimit(1)
            if let meta = currentBookMeta {
                Text(meta)
                    .font(.system(size: 12))
                    .foregroundStyle(p.text3)
                    .lineLimit(1)
            }
            if !player.state.err.isEmpty {
                VStack(spacing: 6) {
                    Text(player.state.err)
                        .font(.system(size: 12))
                        .foregroundStyle(p.err)
                        .multilineTextAlignment(.center)
                    Button {
                        UIPasteboard.general.string = env.log.dump()
                        env.toasts.show("已复制诊断日志")
                    } label: {
                        Label("复制日志", systemImage: "doc.on.doc")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(p.accentTint))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("复制诊断日志")
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 控制

    private func controlsSection(_ p: ThemePalette) -> some View {
        HStack(spacing: 22) {
            Button {
                player.cycleSpeed()
            } label: {
                Text(TSFormat.speed(player.state.speed))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(p.text)
                    .frame(minWidth: 48, minHeight: 36)
                    .glassSurface(.capsule, palette: p, scheme: p.scheme, tint: 0.35, elevation: .chrome)
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel("倍速")

            controlButton("backward.end.fill", p, 19) { player.previous() }
            playButton(p)
            controlButton("forward.end.fill", p, 19) { player.next() }

            SleepButtonView(sleepTimer: player.sleepTimer, palette: p) {
                sheet = .sleep
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func controlButton(_ systemName: String, _ p: ThemePalette, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(p.text)
                .frame(width: 46, height: 46)
                .glassSurface(.circle, palette: p, scheme: p.scheme, tint: 0.35, elevation: .chrome)
        }
        .buttonStyle(GlassPressStyle())
    }

    private func playButton(_ p: ThemePalette) -> some View {
        Button {
            player.togglePlayPause()
        } label: {
            ZStack {
                if player.isBuffering && !player.state.ready {
                    ProgressView()
                        .tint(p.onAccent)
                        .scaleEffect(0.85)
                } else {
                    Image(systemName: player.state.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(p.onAccent)
                        .offset(x: player.state.playing ? 0 : 2)
                }
            }
            .frame(width: 68, height: 68)
            .glassAccent(.circle, palette: p, scheme: p.scheme, elevation: .card)
        }
        .buttonStyle(GlassPressStyle())
        .accessibilityLabel(player.state.playing ? "暂停" : "播放")
    }

    private func pillsSection(_ p: ThemePalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pill("−\(Int(store.settings.stepBack)) 秒", p, nil) { player.skipBackward() }
                pill("+\(Int(store.settings.stepForward)) 秒", p, nil) { player.skipForward() }
                pill(store.settings.loop == .one ? "单集循环" : "顺序播放", p, "repeat") { player.toggleLoop() }
                pill("选集", p, "list.bullet") { sheet = .chapters }
                pill("片头片尾", p, "scissors") { sheet = .ab }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
        }
    }

    private func pill(_ title: String, _ p: ThemePalette, _ icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(p.text)
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .glassSurface(.capsule, palette: p, scheme: p.scheme, tint: 0.35, elevation: .chrome)
        }
        .buttonStyle(GlassPressStyle())
    }

    private func queueTip(_ p: ThemePalette) -> some View {
        var parts: [String] = []
        if player.queue.count > 0, player.queueIndex >= 0 {
            parts.append("第 \(player.queueIndex + 1) / \(player.queue.count) 集")
        }
        let ab = currentAB
        if ab.intro > 0 { parts.append("片头 \(Int(ab.intro))s") }
        if ab.outro > 0 { parts.append("片尾 \(Int(ab.outro))s") }
        return Text(parts.joined(separator: " · "))
            .font(.system(size: 11.5))
            .foregroundStyle(p.text3)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private var currentAB: ABConfig {
        guard let src = player.currentSource else { return ABConfig() }
        return store.abConfig(srcId: src.id, folder: player.folderName)
    }

    // MARK: - 下滑收起

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                if value.translation.height > 0 && abs(value.translation.width) < value.translation.height {
                    dragDownOffset = value.translation.height
                }
            }
            .onEnded { value in
                let shouldClose = value.translation.height > 90 && abs(value.translation.width) < value.translation.height
                withAnimation(.easeOut(duration: 0.2)) {
                    dragDownOffset = 0
                }
                if shouldClose {
                    router.closePlayer()
                }
            }
    }
}

// MARK: - 进度条（缓冲段 + 拖动）

@MainActor
struct PlayerProgressView: View {
    let palette: ThemePalette
    @EnvironmentObject private var player: AudioPlayerController
    /// 只订阅播放时钟（≤2Hz），不带动整页刷新。
    @EnvironmentObject private var clock: PlaybackClock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragPos: Double?

    var body: some View {
        let dur = clock.dur
        let pos = min(max(0, dragPos ?? clock.pos), max(0.001, dur))
        let ratio: Double = dur > 0 ? min(1, max(0, pos / dur)) : 0
        let bufRatio: Double = dur > 0 ? min(1, max(0, Double(clock.bufMs) / 1000.0 / dur)) : 0
        return VStack(spacing: 4) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.line).frame(height: 4)
                    Capsule().fill(palette.accent.opacity(0.28)).frame(width: width * bufRatio, height: 4)
                    Capsule().fill(palette.accent).frame(width: width * ratio, height: 4)
                    ZStack {
                        Circle().fill(.ultraThinMaterial)
                        Circle().fill(palette.accent.opacity(0.85))
                        Circle().strokeBorder(Glass.rimGradient(palette: palette, scheme: palette.scheme), lineWidth: 1)
                    }
                    .frame(width: 12, height: 12)
                    .scaleEffect(dragPos == nil ? 1 : 16.0 / 12.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.7), value: dragPos == nil)
                    .offset(x: max(0, min(width - 12, width * ratio - 6)))
                    .shadow(color: palette.shadowSoft, radius: 3, x: 0, y: 1)
                }
                .frame(maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard dur > 0 else { return }
                            let r = min(1, max(0, value.location.x / width))
                            dragPos = r * dur
                        }
                        .onEnded { value in
                            defer { dragPos = nil }
                            guard dur > 0 else { return }
                            let r = min(1, max(0, value.location.x / width))
                            player.seek(to: r * dur)
                        }
                )
            }
            .frame(height: 26)
            HStack {
                Text(TSFormat.mmss(pos))
                Spacer()
                Text(TSFormat.mmss(dur))
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(palette.text3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
    }
}

// MARK: - 睡眠按钮 / 睡眠状态 chip

@MainActor
struct SleepButtonView: View {
    @ObservedObject var sleepTimer: SleepTimerController
    let palette: ThemePalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "timer")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(sleepTimer.isActive ? palette.accent : palette.text)
                .frame(width: 46, height: 46)
                .glassSurface(.circle, palette: palette, scheme: palette.scheme, tint: 0.35, elevation: .chrome)
        }
        .buttonStyle(GlassPressStyle())
        .accessibilityLabel("睡眠定时")
    }
}

/// 书签入口 + 睡眠倒计时（含 +10 分钟）+ AirPlay 路由按钮。
@MainActor
struct PlayerExtraRow: View {
    @ObservedObject var sleepTimer: SleepTimerController
    let palette: ThemePalette
    let onBookmarks: () -> Void
    let onSleep: () -> Void
    let onExtend: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBookmarks) {
                Label("书签", systemImage: "bookmark")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .glassSurface(.capsule, palette: palette, scheme: palette.scheme, tint: 0.35, elevation: .chrome)
            }
            .buttonStyle(GlassPressStyle())

            if sleepTimer.isActive {
                HStack(spacing: 6) {
                    Button(action: onSleep) {
                        HStack(spacing: 5) {
                            Image(systemName: "moon.zzz.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text(sleepLabel)
                                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        }
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .glassSurface(.capsule, palette: palette, scheme: palette.scheme, tint: 0.35, elevation: .chrome)
                    }
                    .buttonStyle(GlassPressStyle())

                    Button(action: onExtend) {
                        Text("+10 分")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(palette.accent))
                    }
                    .buttonStyle(GlassPressStyle())
                }
            }

            Spacer(minLength: 0)

            AirPlayRouteButton(tint: palette.text)
        }
        .frame(height: 44)
    }

    private var sleepLabel: String {
        if sleepTimer.stopAfterEpisode { return "播完本集停" }
        return TSFormat.mmss(sleepTimer.remaining)
    }
}
