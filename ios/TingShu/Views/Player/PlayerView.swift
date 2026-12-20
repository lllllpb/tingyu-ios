import SwiftUI
import UIKit

/// 全屏播放器：一屏舞台（封面 → 进度玻璃卡 → 5 键传输行 → 底部玻璃 dock → 状态行）。
@MainActor
struct PlayerView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var sheet: PlayerSheetKind?
    @State private var dragDownOffset: CGFloat = 0

    var body: some View {
        let p = Theme.palette(scheme)
        ZStack {
            Theme.pageBackground(p).ignoresSafeArea()
            stage(p)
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

    // MARK: - 一屏舞台

    private func stage(_ p: ThemePalette) -> some View {
        GeometryReader { geo in
            let compact = geo.size.height < 700 || dynamicTypeSize.isAccessibilitySize
            if compact {
                ScrollView(showsIndicators: false) {
                    stageContent(p, fill: false)
                }
            } else {
                stageContent(p, fill: true)
            }
        }
    }

    private func stageContent(_ p: ThemePalette, fill: Bool) -> some View {
        VStack(spacing: 0) {
            topbar(p)
                .contentShape(Rectangle())
                .gesture(dismissDrag)
            Spacer(minLength: 6)
            artSection(p)
            trackSection(p)
            Spacer(minLength: 10)
            bottomBlock(p)
        }
        .frame(maxWidth: .infinity, maxHeight: fill ? CGFloat.infinity : nil, alignment: .top)
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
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

    private var trackSubtitle: String {
        var parts: [String] = []
        let folder = player.folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        parts.append(folder.isEmpty ? "小小书房" : folder)
        if let meta = currentBookMeta, !meta.isEmpty {
            parts.append(meta)
        }
        return parts.joined(separator: " · ")
    }

    private func artSection(_ p: ThemePalette) -> some View {
        let title = player.state.title.isEmpty ? "未在播放" : player.state.title
        return BookCoverView(title: title, coverURL: currentCoverURL, cornerRadius: 22)
            .frame(maxWidth: 258, maxHeight: 258)
            .padding(12)
            .glassSurface(.rounded(28), palette: p, scheme: p.scheme, tint: 0.30, elevation: .card)
            .frame(maxWidth: .infinity)
            .scaleEffect(player.state.playing ? 1.0 : 0.985)
            .animation(.easeInOut(duration: 0.4), value: player.state.playing)
            .contentTransition(.opacity)
            .animation(.easeInOut(duration: 0.22), value: player.state.title)
    }

    private func trackSection(_ p: ThemePalette) -> some View {
        VStack(spacing: 4) {
            Text(player.state.title.isEmpty ? "未在播放" : player.state.title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(p.text)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
                .contentTransition(.opacity)
            Text(trackSubtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(p.text2)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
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
                .padding(.bottom, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.22), value: player.state.title)
    }

    // MARK: - 底部区（进度 / 传输 / dock / 状态行）

    private func bottomBlock(_ p: ThemePalette) -> some View {
        VStack(spacing: 10) {
            PlayerProgressView(palette: p)
            transportSection(p)
            dockSection(p)
            statusRow(p)
        }
    }

    private func transportSection(_ p: ThemePalette) -> some View {
        HStack(spacing: 8) {
            transportButton("backward.end.fill", "上一集", p) {
                player.previous()
            }
            skipButton("−\(Int(store.settings.stepBack))", "快退 \(Int(store.settings.stepBack)) 秒", p) {
                player.skipBackward()
            }
            playButton(p)
            skipButton("+\(Int(store.settings.stepForward))", "快进 \(Int(store.settings.stepForward)) 秒", p) {
                player.skipForward()
            }
            transportButton("forward.end.fill", "下一集", p) {
                player.next()
            }
        }
    }

    private func transportButton(_ systemName: String, _ hint: String, _ p: ThemePalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(p.text)
                .frame(width: 46, height: 46)
                .glassSurface(.circle, palette: p, scheme: p.scheme, tint: 0.35, elevation: .chrome)
        }
        .buttonStyle(GlassPressStyle())
        .accessibilityLabel(hint)
        .frame(maxWidth: .infinity)
    }

    private func skipButton(_ title: String, _ hint: String, _ p: ThemePalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(p.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 46, height: 46)
                .glassSurface(.circle, palette: p, scheme: p.scheme, tint: 0.35, elevation: .chrome)
        }
        .buttonStyle(GlassPressStyle())
        .accessibilityLabel(hint)
        .frame(maxWidth: .infinity)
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
        .frame(maxWidth: .infinity)
    }

    // MARK: - 次级 dock（一条玻璃导轨，6 等分）

    private var speedIcon: String {
        UIImage(systemName: "gauge.with.dots.needle.33percent") != nil
            ? "gauge.with.dots.needle.33percent"
            : "speedometer"
    }

    private var loopTitle: String {
        store.settings.loop == .one ? "单集循环" : "顺序播放"
    }

    private func dockSection(_ p: ThemePalette) -> some View {
        HStack(spacing: 0) {
            dockButton(icon: speedIcon, title: TSFormat.speed(player.state.speed), hint: "倍速", p: p) {
                player.cycleSpeed()
            }
            dockDivider(p)
            dockButton(icon: "repeat", title: loopTitle, hint: loopTitle, p: p) {
                player.toggleLoop()
            }
            dockDivider(p)
            dockButton(icon: "list.bullet", title: "选集", hint: "选集", p: p) {
                sheet = .chapters
            }
            dockDivider(p)
            dockButton(icon: "scissors", title: "片头片尾", hint: "片头片尾", p: p) {
                sheet = .ab
            }
            dockDivider(p)
            dockButton(icon: "bookmark", title: "书签", hint: "书签", p: p) {
                sheet = .bookmarks
            }
            dockDivider(p)
            SleepDockButton(sleepTimer: player.sleepTimer, palette: p) {
                sheet = .sleep
            }
        }
        .padding(.vertical, 8)
        .glassSurface(.capsule, palette: p, scheme: p.scheme, tint: 0.35, elevation: .chrome)
    }

    private func dockDivider(_ p: ThemePalette) -> some View {
        Rectangle()
            .fill(p.line.opacity(0.6))
            .frame(width: 1, height: 22)
    }

    private func dockButton(icon: String, title: String, hint: String, p: ThemePalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(p.text)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(GlassPressStyle())
        .frame(maxWidth: .infinity)
        .accessibilityLabel(hint)
    }

    // MARK: - 状态行

    private var currentAB: ABConfig {
        guard let src = player.currentSource else { return ABConfig() }
        return store.abConfig(srcId: src.id, folder: player.folderName)
    }

    private var queueTipText: String {
        var parts: [String] = []
        if player.queue.count > 0, player.queueIndex >= 0 {
            parts.append("第 \(player.queueIndex + 1) / \(player.queue.count) 集")
        }
        let ab = currentAB
        if ab.intro > 0 { parts.append("片头 \(Int(ab.intro))s") }
        if ab.outro > 0 { parts.append("片尾 \(Int(ab.outro))s") }
        return parts.joined(separator: " · ")
    }

    private func statusRow(_ p: ThemePalette) -> some View {
        PlayerStatusRow(
            sleepTimer: player.sleepTimer,
            palette: p,
            queueTip: queueTipText,
            onSleep: { sheet = .sleep },
            onExtend: { player.extendSleep() }
        )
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

// MARK: - 睡眠 dock 项（仅睡眠状态变化时局部刷新）

@MainActor
private struct SleepDockButton: View {
    @ObservedObject var sleepTimer: SleepTimerController
    let palette: ThemePalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: "timer")
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(sleepTimer.isActive ? palette.accent : palette.text)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(GlassPressStyle())
        .frame(maxWidth: .infinity)
        .accessibilityLabel("睡眠定时")
    }

    private var title: String {
        guard sleepTimer.isActive else { return "睡眠" }
        if sleepTimer.stopAfterEpisode { return "播完停" }
        return TSFormat.mmss(sleepTimer.remaining)
    }
}

// MARK: - 状态行（睡眠 chip/+10 或队列文案 + AirPlay）

@MainActor
private struct PlayerStatusRow: View {
    @ObservedObject var sleepTimer: SleepTimerController
    let palette: ThemePalette
    let queueTip: String
    let onSleep: () -> Void
    let onExtend: () -> Void

    var body: some View {
        HStack(spacing: 8) {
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
                        .padding(.vertical, 4)
                        .glassSurface(.capsule, palette: palette, scheme: palette.scheme, tint: 0.35, elevation: .chrome)
                    }
                    .buttonStyle(GlassPressStyle())
                    .accessibilityLabel("睡眠定时")

                    Button(action: onExtend) {
                        Text("+10 分")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(palette.accent))
                    }
                    .buttonStyle(GlassPressStyle())
                    .accessibilityLabel("延长 10 分钟")
                }
            } else {
                Text(queueTip)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            AirPlayRouteButton(tint: palette.text)
        }
        .frame(height: 28)
    }

    private var sleepLabel: String {
        if sleepTimer.stopAfterEpisode { return "播完本集停" }
        return TSFormat.mmss(sleepTimer.remaining)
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
                    Capsule().fill(palette.line).frame(height: 5)
                    Capsule().fill(palette.accent.opacity(0.28)).frame(width: width * bufRatio, height: 5)
                    Capsule().fill(palette.accent).frame(width: width * ratio, height: 5)
                    ZStack {
                        Circle().fill(.ultraThinMaterial)
                        Circle().fill(palette.accent.opacity(0.85))
                        Circle().strokeBorder(Glass.rimGradient(palette: palette, scheme: palette.scheme), lineWidth: 1)
                    }
                    .frame(width: 14, height: 14)
                    .scaleEffect(dragPos == nil ? 1 : 18.0 / 14.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.7), value: dragPos == nil)
                    .offset(x: max(0, min(width - 14, width * ratio - 7)))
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
            .frame(height: 28)
            HStack {
                Text(TSFormat.mmss(pos))
                    .foregroundStyle(palette.text2)
                Spacer()
                Text(TSFormat.mmss(dur))
                    .foregroundStyle(palette.text3)
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassSurface(.rounded(22), palette: palette, scheme: palette.scheme, tint: 0.30, elevation: .chrome)
    }
}
