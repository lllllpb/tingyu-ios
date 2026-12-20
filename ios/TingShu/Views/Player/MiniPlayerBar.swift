import SwiftUI

/// 底部悬浮药丸迷你播放条（毛玻璃）：圆角封面 + 书名/当前集 + 选集/播放暂停/下一集；点击展开播放器。
@MainActor
struct MiniPlayerBar: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var clock: PlaybackClock
    @Environment(\.colorScheme) private var scheme

    @State private var showChapters = false

    var body: some View {
        let p = Theme.palette(scheme)
        let st = player.state
        let ratio: Double = clock.dur > 0 ? min(1, max(0, clock.pos / clock.dur)) : 0
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    router.openPlayer()
                } label: {
                    HStack(spacing: 10) {
                        BookCoverView(title: coverTitle, coverURL: coverURL, cornerRadius: 10)
                            .frame(width: 42, height: 42)
                            .shadow(color: p.shadowSoft, radius: 4, x: 0, y: 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayTitle)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(p.text)
                                .lineLimit(1)
                            Text(episodeTitle)
                                .font(.system(size: 11))
                                .foregroundStyle(p.text3)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel("展开播放器")

                miniButton("list.bullet", p, "选集") { showChapters = true }
                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: st.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(p.onAccent)
                        .frame(width: 36, height: 36)
                        .glassAccent(.circle, palette: p, scheme: scheme, elevation: .chrome)
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel(st.playing ? "暂停" : "播放")
                miniButton("forward.end.fill", p, "下一集") { player.next() }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(p.line.opacity(0.6))
                    Capsule().fill(LinearGradient(colors: [p.accent, p.accent.opacity(0.7)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * CGFloat(ratio))
                }
            }
            .frame(height: 2)
            .padding(.horizontal, 18)
            .padding(.bottom, 7)
        }
        .clipShape(Capsule())
        .glassSurface(.capsule, palette: p, scheme: scheme, tint: 0.42, elevation: .floating)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .sheet(isPresented: $showChapters) {
            ChaptersSheet()
                .environmentObject(env)
                .environmentObject(player)
                .environmentObject(clock)
                .environmentObject(store)
                .environmentObject(router)
                .environmentObject(env.covers)
        }
    }

    private func miniButton(_ systemName: String, _ p: ThemePalette, _ hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(p.text)
                .frame(width: 32, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(GlassPressStyle())
        .accessibilityLabel(hint)
    }

    private var displayTitle: String {
        if let src = player.currentSource {
            var candidates = [player.currentDirId]
            let trimmed = player.currentDirId.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "0" || trimmed == "/" || trimmed == src.id {
                candidates.append(src.id)
            }
            for candidate in candidates {
                if let book = store.book(id: Book.makeId(sourceId: src.id, dirId: candidate)),
                   !book.displayTitle.isEmpty {
                    return book.displayTitle
                }
            }
        }
        if !player.folderName.isEmpty { return player.folderName }
        return player.state.title.isEmpty ? "未在播放" : player.state.title
    }

    private var episodeTitle: String {
        if !player.state.title.isEmpty { return player.state.title }
        return player.folderName.isEmpty ? "小小书房" : player.folderName
    }

    private var coverTitle: String {
        player.state.title.isEmpty ? "听屿" : player.state.title
    }

    private var coverURL: String? {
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
}
