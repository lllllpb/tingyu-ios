import SwiftUI

/// 手动刮削全流程：任意关键词 → 多源候选列表（来源/书名/作者/演播/集数/封面）→ 选中 → 写入或清空字段。
/// 自动刮削只作预填，手动选择始终可用。
@MainActor
struct ManualScrapeSheet: View {
    let bookId: String

    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var keyword = ""
    @State private var searching = false
    @State private var searchingOnce = false
    @State private var candidates: [AudiobookHit] = []
    @State private var selected: AudiobookHit?
    @State private var message: String?
    @State private var didPrefill = false

    private var book: Book? { store.book(id: bookId) }

    var body: some View {
        let p = Theme.palette(scheme)
        NavigationStack {
            VStack(spacing: 0) {
                header(p)
                searchBar(p)
                if let message, !message.isEmpty {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(p.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 6)
                }
                list(p)
                footer(p)
            }
            .background(p.bg.ignoresSafeArea())
            .navigationBarHidden(true)
            .onAppear {
                guard !didPrefill else { return }
                didPrefill = true
                if let book {
                    let cleaned = ScrapeNaming.cleanBookTitle(book.folderName.isEmpty ? book.displayTitle : book.folderName)
                    keyword = cleaned.isEmpty ? book.displayTitle : cleaned
                }
            }
        }
    }

    private func header(_ p: ThemePalette) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("手动刮削")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(p.text)
                if let book {
                    Text("当前：《\(book.displayTitle)》")
                        .font(.system(size: 12))
                        .foregroundStyle(p.text2)
                        .lineLimit(1)
                    Text(fieldSummary(book))
                        .font(.system(size: 11))
                        .foregroundStyle(p.text3)
                        .lineLimit(2)
                }
                Text("任意关键词搜索，多来源候选任选；写入会锁定封面，清空恢复目录默认。")
                    .font(.system(size: 11))
                    .foregroundStyle(p.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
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
        .padding(.bottom, 10)
    }

    private func fieldSummary(_ book: Book) -> String {
        var parts: [String] = []
        parts.append("书名 \(book.title.isEmpty ? book.displayTitle : book.title)")
        parts.append("作者 \(book.author.isEmpty ? "—" : book.author)")
        parts.append("演播 \(book.narrator.isEmpty ? "—" : book.narrator)")
        parts.append("封面 \(book.coverSource.displayName)")
        return parts.joined(separator: " · ")
    }

    private func searchBar(_ p: ThemePalette) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(p.text3)
            TextField("输入任意关键词（书名 / 作者 / 演播）", text: $keyword)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .font(.system(size: 14))
                .foregroundStyle(p.text)
                .onSubmit { runSearch() }
            if !keyword.isEmpty && !searching {
                Button {
                    keyword = ""
                    candidates = []
                    selected = nil
                    message = nil
                } label: {
                    Text("清除")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.accent)
                }
                .buttonStyle(.plain)
            }
            Button {
                runSearch()
            } label: {
                if searching {
                    ProgressView().scaleEffect(0.7)
                } else {
                    Text("搜索")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.onAccent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(p.accent))
            .buttonStyle(.plain)
            .disabled(searching)
            .opacity(searching ? 0.6 : 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func list(_ p: ThemePalette) -> some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 8) {
                if searching && candidates.isEmpty {
                    ProgressView()
                        .padding(.top, 30)
                } else if candidates.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: searchingOnce ? "tray" : "magnifyingglass")
                            .font(.system(size: 24))
                            .foregroundStyle(p.text3)
                        Text(searchingOnce ? "没有找到候选，换个关键词试试" : "输入关键词后点「搜索」查看候选")
                            .font(.system(size: 13))
                            .foregroundStyle(p.text2)
                    }
                    .padding(.top, 36)
                } else {
                    ForEach(Array(candidates.enumerated()), id: \.offset) { idx, hit in
                        candidateRow(idx: idx, hit: hit, p)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
        }
    }

    private func candidateRow(idx: Int, hit: AudiobookHit, _ p: ThemePalette) -> some View {
        let isSelected = selected == hit
        return Button {
            selected = hit
        } label: {
            HStack(alignment: .top, spacing: 10) {
                coverThumb(hit, p)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(hit.source.displayName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(p.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(p.accentTint))
                        Text(hit.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(p.text)
                            .lineLimit(2)
                    }
                    Text("作者：\(hit.author.isEmpty ? "—" : hit.author) · 演播：\(hit.narrator.isEmpty ? "—" : hit.narrator)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.text2)
                        .lineLimit(1)
                    Text("\(hit.trackCount > 0 ? "\(hit.trackCount) 集" : "集数未知")\(hit.finished == true ? " · 已完结" : "")\(hit.playCount > 0 ? " · 播放 \(hit.playCount)" : "")")
                        .font(.system(size: 11))
                        .foregroundStyle(p.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isSelected ? p.accent : p.line2)
                    .padding(.top, 2)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(isSelected ? p.accentTint : p.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(isSelected ? p.accent.opacity(0.55) : p.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func coverThumb(_ hit: AudiobookHit, _ p: ThemePalette) -> some View {
        Group {
            if let url = URL(string: hit.coverURL), !hit.coverURL.isEmpty {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        coverPlaceholder(hit.title, p)
                    }
                }
            } else {
                coverPlaceholder(hit.title, p)
            }
        }
        .frame(width: 46, height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))
    }

    private func coverPlaceholder(_ title: String, _ p: ThemePalette) -> some View {
        ZStack {
            p.card2
            Image(systemName: "music.note")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(p.text3)
        }
    }

    private func footer(_ p: ThemePalette) -> some View {
        let canWrite = selected != nil
        return HStack(spacing: 10) {
            Button {
                env.library.clearManualScrapeFields(bookId: bookId)
                env.toasts.show("已清空刮削字段")
                dismiss()
            } label: {
                Text("清空字段")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.err)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button {
                guard let selected else { return }
                env.library.applyManualScrape(bookId: bookId, candidate: selected)
                env.toasts.show("已写入所选刮削结果")
                dismiss()
            } label: {
                Text("写入所选")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accent))
            }
            .buttonStyle(.plain)
            .disabled(!canWrite)
            .opacity(canWrite ? 1 : 0.45)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(p.bg.ignoresSafeArea(edges: .bottom))
    }

    private func runSearch() {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty, !searching else { return }
        searching = true
        searchingOnce = true
        message = nil
        selected = nil
        Task {
            let result = await env.library.searchManualCandidates(keyword: kw)
            searching = false
            candidates = result
            message = result.isEmpty ? nil : "找到 \(result.count) 个候选，点选后写入或清空字段"
        }
    }
}
