import SwiftUI

/// 底部悬浮迷你播放条：顶部进度细线 + 封面 + 标题/专辑 + 上一集/播放/下一集；点击展开播放器。
@MainActor
struct MiniPlayerBar: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var player: AudioPlayerController
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Theme.palette(scheme)
        let st = player.state
        let ratio: Double = st.dur > 0 ? min(1, max(0, st.pos / st.dur)) : 0
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(p.line.opacity(0.6))
                    Rectangle().fill(p.accent).frame(width: geo.size.width * ratio)
                }
            }
            .frame(height: 2)

            HStack(spacing: 8) {
                Button {
                    router.openPlayer()
                } label: {
                    HStack(spacing: 10) {
                        BookCoverView(title: coverTitle, coverURL: coverURL, cornerRadius: 8)
                            .frame(width: 40, height: 40)
                            .shadow(color: p.shadowSoft, radius: 4, x: 0, y: 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(st.title.isEmpty ? "未在播放" : st.title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(p.text)
                                .lineLimit(1)
                            Text(player.folderName.isEmpty ? "小小书房" : player.folderName)
                                .font(.system(size: 11))
                                .foregroundStyle(p.text3)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                miniButton("backward.end.fill", p, 13) { player.previous() }
                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: st.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(p.onAccent)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(p.accent))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(st.playing ? "暂停" : "播放")
                miniButton("forward.end.fill", p, 13) { player.next() }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).fill(p.card.opacity(0.97)))
        .clipShape(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous))
        .shadow(color: p.shadowMini, radius: 18, x: 0, y: 8)
        .overlay(RoundedRectangle(cornerRadius: Theme.rMd, style: .continuous).strokeBorder(p.line, lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func miniButton(_ systemName: String, _ p: ThemePalette, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(p.text)
                .frame(width: 32, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var coverTitle: String {
        player.state.title.isEmpty ? "听书" : player.state.title
    }

    private var coverURL: String? {
        guard let src = player.currentSource else { return nil }
        return store.albumMeta(srcId: src.id, folderId: player.currentDirId)?.cover
    }
}
