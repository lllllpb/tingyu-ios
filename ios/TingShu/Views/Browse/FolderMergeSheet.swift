import SwiftUI

/// 手动合并刮削：多选目录 → 调整卷序 → 合并成一本 → 一次刮削（可再从书籍详情撤销拆分）。
@MainActor
struct FolderMergeSheet: View {
    let sourceId: String
    let parentPath: String
    let parentName: String
    /// 共同父目录 dirId（可选；重扫时屏蔽父目录自动书）。
    let parentDirId: String?
    let initialSelections: [FolderMergeSelection]
    /// 合并成功回调（取消不触发）；供上层联动关闭/刷新。
    let onMerged: (() -> Void)?

    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var selections: [FolderMergeSelection]
    @State private var title: String
    @State private var merging = false
    @State private var errorText: String?

    init(sourceId: String, parentPath: String, parentName: String, selections: [FolderMergeSelection], parentDirId: String? = nil, onMerged: (() -> Void)? = nil) {
        self.sourceId = sourceId
        self.parentPath = parentPath
        self.parentName = parentName
        self.parentDirId = parentDirId
        self.initialSelections = selections
        self.onMerged = onMerged
        _selections = State(initialValue: selections)
        let cleanParent = ScrapeNaming.cleanBookTitle(parentName)
        let parentIsCategory = parentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ["音书", "有声", "夸克云盘"].contains(parentName)
        let defaultTitle: String
        if parentIsCategory {
            let first = selections.first.map { ScrapeNaming.cleanBookTitle($0.name) } ?? ""
            defaultTitle = first.isEmpty ? "合并书" : first
        } else {
            defaultTitle = cleanParent.isEmpty ? parentName : cleanParent
        }
        _title = State(initialValue: defaultTitle)
    }

    var body: some View {
        let p = Theme.palette(scheme)
        NavigationStack {
            VStack(spacing: 0) {
                header(p)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("书名")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.text3)
                        TextField("合并后的书名", text: $title)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .font(.system(size: 14))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                            .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                        Text("卷序（从上到下即播放顺序，可上下调整）")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.text3)
                            .padding(.top, 4)
                        ForEach(Array(selections.enumerated()), id: \.element.id) { idx, sel in
                            volumeRow(idx: idx, sel: sel, p)
                        }
                        if let errorText {
                            Text(errorText)
                                .font(.system(size: 12))
                                .foregroundStyle(p.err)
                                .padding(.top, 4)
                        }
                    }
                    .padding(18)
                }
                footer(p)
            }
            .background(p.bg.ignoresSafeArea())
            .navigationBarHidden(true)
        }
    }

    private func header(_ p: ThemePalette) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("合并目录刮削")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(p.text)
                Text("\(selections.count) 个目录 · 合并后一次刮削，可在书籍详情撤销拆分")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text3)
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
        .padding(.bottom, 8)
    }

    private func volumeRow(idx: Int, sel: FolderMergeSelection, _ p: ThemePalette) -> some View {
        HStack(spacing: 10) {
            Text("\(idx + 1)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(p.accent)
                .frame(width: 26, height: 26)
                .background(Capsule().fill(p.accentTint))
            VStack(alignment: .leading, spacing: 2) {
                Text(sel.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                if !sel.dirPath.isEmpty {
                    Text(sel.dirPath)
                        .font(.system(size: 10.5))
                        .foregroundStyle(p.text3)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button {
                move(idx, by: -1)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(idx == 0 ? p.line2 : p.text)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(p.card))
            }
            .buttonStyle(.plain)
            .disabled(merging || idx == 0)
            .opacity(merging || idx == 0 ? 0.4 : 1)
            .accessibilityLabel("上移 \(sel.name)")

            Button {
                move(idx, by: 1)
            } label: {
                Image(systemName: "arrow.down")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(idx == selections.count - 1 ? p.line2 : p.text)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(p.card))
            }
            .buttonStyle(.plain)
            .disabled(merging || idx == selections.count - 1)
            .opacity(merging || idx == selections.count - 1 ? 0.4 : 1)
            .accessibilityLabel("下移 \(sel.name)")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
    }

    private func footer(_ p: ThemePalette) -> some View {
        let disabled = merging || selections.count < 2
        return HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Text("取消")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.text2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(merging)

            Button {
                runMerge()
            } label: {
                Text(merging ? "合并并刮削中…" : "合并并刮削 (\(selections.count))")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accent))
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .opacity(disabled ? 0.45 : 1)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(p.bg.ignoresSafeArea(edges: .bottom))
    }

    private func move(_ index: Int, by delta: Int) {
        let target = index + delta
        guard index >= 0, index < selections.count, target >= 0, target < selections.count else { return }
        selections.swapAt(index, target)
    }

    private func runMerge() {
        guard !merging, selections.count >= 2 else { return }
        merging = true
        errorText = nil
        let chosenTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let id = await env.library.mergeFolders(
                sourceId: sourceId,
                parentPath: parentPath,
                title: chosenTitle.isEmpty ? parentName : chosenTitle,
                selections: selections,
                parentDirId: parentDirId
            )
            merging = false
            if id != nil {
                env.toasts.show("已合并为一本并开始刮削")
                onMerged?()
                dismiss()
            } else {
                errorText = "合并失败：选中的目录里没有音频，或正在扫描/刮削中"
            }
        }
    }
}
