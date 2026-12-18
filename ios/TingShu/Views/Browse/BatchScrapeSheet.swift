import SwiftUI

struct ScrapeTarget: Identifiable, Hashable {
    var id: String
    var name: String
    var path: String
}

/// 批量刮削面板：逐行显示 `搜索中… / ✓ 书名 / 用原名`，支持「清空重刮」。
@MainActor
struct BatchScrapeSheet: View {
    let sourceId: String
    let sourceName: String
    let targets: [ScrapeTarget]

    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    enum RowState: Equatable {
        case pending
        case scraping
        case ok(String)
        case failed
    }

    @State private var states: [String: RowState] = [:]
    @State private var running = false
    @State private var started = false
    @State private var summary: String?

    var body: some View {
        let p = Theme.palette(scheme)
        VStack(spacing: 0) {
            header(p)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    if let summary, !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(p.text2)
                            .padding(.bottom, 2)
                    }
                    if targets.isEmpty {
                        Text("这个目录里没有可刮削的专辑")
                            .font(.system(size: 13))
                            .foregroundStyle(p.text2)
                            .padding(.top, 20)
                    } else {
                        ForEach(targets) { target in
                            row(target, p)
                        }
                    }
                }
                .padding(18)
            }
            footer(p)
        }
        .background(p.bg.ignoresSafeArea())
        .onAppear {
            if !started {
                started = true
                start()
            }
        }
    }

    private func header(_ p: ThemePalette) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("批量刮削")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(p.text)
                Text("\(targets.count) 个目录 · 百度百科候选名最多 4 个")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text3)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(p.text2)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(p.card))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 6)
    }

    private func row(_ target: ScrapeTarget, _ p: ThemePalette) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(target.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                Text(stateText(target))
                    .font(.system(size: 11.5))
                    .foregroundStyle(stateColor(target, p))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            statusIcon(target, p)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
    }

    @ViewBuilder
    private func statusIcon(_ target: ScrapeTarget, _ p: ThemePalette) -> some View {
        switch states[target.id] ?? .pending {
        case .pending:
            Image(systemName: "circle").foregroundStyle(p.line2)
        case .scraping:
            ProgressView().scaleEffect(0.8)
        case .ok:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(p.ok)
        case .failed:
            Image(systemName: "minus.circle").foregroundStyle(p.text3)
        }
    }

    private func stateText(_ target: ScrapeTarget) -> String {
        switch states[target.id] ?? .pending {
        case .pending: return "等待中"
        case .scraping: return "搜索中…"
        case .ok(let title): return "已找到《\(title)》"
        case .failed: return "用原名"
        }
    }

    private func stateColor(_ target: ScrapeTarget, _ p: ThemePalette) -> Color {
        switch states[target.id] ?? .pending {
        case .ok: return p.ok
        case .failed: return p.text3
        default: return p.text2
        }
    }

    private func footer(_ p: ThemePalette) -> some View {
        HStack(spacing: 10) {
            Button {
                clearAndRescrape()
            } label: {
                Text("清空重刮")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.text2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(running || targets.isEmpty)
            .opacity(running || targets.isEmpty ? 0.45 : 1)

            Button {
                dismiss()
            } label: {
                Text(running ? "刮削中…" : "完成")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accent))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(p.bg.ignoresSafeArea(edges: .bottom))
    }

    // MARK: - 刮削流程

    private func start() {
        guard !running, !targets.isEmpty else { return }
        running = true
        summary = nil
        var initial: [String: RowState] = [:]
        for target in targets { initial[target.id] = .pending }
        states = initial
        Task {
            var okCount = 0
            var failCount = 0
            for target in targets {
                states[target.id] = .scraping
                let outcome = await env.resolver.scrapeAlbum(folderName: target.name)
                save(target: target, outcome: outcome)
                if outcome.failed {
                    failCount += 1
                    states[target.id] = .failed
                } else {
                    okCount += 1
                    states[target.id] = .ok(outcome.title.isEmpty ? target.name : outcome.title)
                    if !outcome.cover.isEmpty {
                        env.covers.load(coverURL: outcome.cover)
                    }
                }
            }
            summary = "完成：成功 \(okCount) · 用原名 \(failCount)"
            running = false
        }
    }

    private func save(target: ScrapeTarget, outcome: MediaResolver.ScrapeOutcome) {
        var record = store.albumMeta(srcId: sourceId, folderId: target.id)
            ?? AlbumMeta(srcId: sourceId, srcName: sourceName, id: target.id, path: target.path, name: target.name)
        let folderCover = record.coverFrom == "folder" && !record.cover.isEmpty
        if !folderCover {
            record.cover = outcome.cover
            record.coverFrom = nil
        }
        record.title = outcome.title.isEmpty ? target.name : outcome.title
        record.author = outcome.author
        record.narrator = outcome.narrator
        record.desc = outcome.desc
        record.url = outcome.url
        record.failed = outcome.failed
        record.at = Date().timeIntervalSince1970 * 1000
        store.setAlbumMeta(record, srcId: sourceId, folderId: target.id)
    }

    private func clearAndRescrape() {
        guard !running else { return }
        for target in targets {
            store.removeAlbumMeta(srcId: sourceId, folderId: target.id)
        }
        start()
    }
}
