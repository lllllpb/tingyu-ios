import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 来源编辑：夸克 Cookie（自动剥前缀）/ WebDAV（补 http://）/ 本地文件夹（security-scoped bookmark）。
/// 添加前必须先「测试连接」通过（对应原版 app.js 的 check）。
@MainActor
struct SourceEditorSheet: View {
    let editing: Source?
    var onSaved: (Source) -> Void

    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var kind: SourceKind
    @State private var name: String
    @State private var cookie: String
    @State private var base: String
    @State private var user: String
    @State private var pass: String
    @State private var bookmark: String?
    @State private var folderName: String
    @State private var showFolderPicker = false
    @State private var testing = false
    @State private var testMessage: String?
    @State private var testOK = false

    init(editing: Source?, onSaved: @escaping (Source) -> Void = { _ in }) {
        self.editing = editing
        self.onSaved = onSaved
        _kind = State(initialValue: editing?.type ?? .quark)
        _name = State(initialValue: editing?.name ?? "")
        _cookie = State(initialValue: editing?.cookie ?? "")
        _base = State(initialValue: editing?.base ?? "")
        _user = State(initialValue: editing?.user ?? "")
        _pass = State(initialValue: editing?.pass ?? "")
        _bookmark = State(initialValue: editing?.bookmark)
        _folderName = State(initialValue: editing?.name ?? "")
    }

    var body: some View {
        let p = Theme.palette(scheme)
        VStack(spacing: 0) {
            header(p)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    if editing == nil {
                        Picker("来源类型", selection: $kind) {
                            ForEach(SourceKind.allCases, id: \.self) { k in
                                Text(k.displayName).tag(k)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        label("名称", p)
                        inputField("给这个来源起个名字（可留空）", text: $name, p: p)
                    }
                    kindFields(p)
                    testSection(p)
                    if editing != nil {
                        Button {
                            deleteCurrent()
                        } label: {
                            Label("删除这个来源", systemImage: "trash")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(p.err)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.err.opacity(0.4), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            footer(p)
        }
        .background(p.bg.ignoresSafeArea())
        .sheet(isPresented: $showFolderPicker) {
            FolderPickerView { url in
                handlePicked(url)
            }
        }
        .onChange(of: kind) { _ in resetTest() }
        .onChange(of: cookie) { _ in resetTest() }
        .onChange(of: base) { _ in resetTest() }
        .onChange(of: user) { _ in resetTest() }
        .onChange(of: pass) { _ in resetTest() }
    }

    // MARK: - 头部

    private func header(_ p: ThemePalette) -> some View {
        HStack {
            Text(editing == nil ? "添加来源" : "编辑来源")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(p.text)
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

    // MARK: - 表单

    private func label(_ text: String, _ p: ThemePalette) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(p.text2)
    }

    private func inputField(_ placeholder: String, text: Binding<String>, p: ThemePalette) -> some View {
        TextField(placeholder, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled(true)
            .font(.system(size: 15))
            .foregroundStyle(p.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
    }

    private func secureField(_ placeholder: String, text: Binding<String>, p: ThemePalette) -> some View {
        SecureField(placeholder, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled(true)
            .font(.system(size: 15))
            .foregroundStyle(p.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
    }

    @ViewBuilder
    private func kindFields(_ p: ThemePalette) -> some View {
        switch kind {
        case .quark:
            VStack(alignment: .leading, spacing: 6) {
                label("Cookie", p)
                TextEditor(text: $cookie)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(p.text)
                    .frame(minHeight: 120)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                    .scrollContentBackground(.hidden)
                Text("直接粘贴浏览器复制的 Cookie，会自动去掉「Cookie:」前缀与换行。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text3)
            }
        case .webdav:
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    label("地址", p)
                    inputField("例如 192.168.1.145:5005 或 https://dav.example.com", text: $base, p: p)
                    Text("缺协议会自动补 http://，末尾斜杠会自动去掉。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.text3)
                }
                VStack(alignment: .leading, spacing: 6) {
                    label("用户名（可留空）", p)
                    inputField("username", text: $user, p: p)
                }
                VStack(alignment: .leading, spacing: 6) {
                    label("密码（可留空）", p)
                    secureField("password", text: $pass, p: p)
                }
            }
        case .local:
            VStack(alignment: .leading, spacing: 6) {
                label("本地文件夹", p)
                Button {
                    showFolderPicker = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.badge.plus")
                            .foregroundStyle(p.accent)
                        Text(bookmark == nil ? "选择文件夹…" : "重新选择文件夹…")
                            .font(.system(size: 15))
                            .foregroundStyle(p.text)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                if bookmark != nil {
                    Label("已授权：\(folderName.isEmpty ? "本地文件夹" : folderName)", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(p.ok)
                }
                Text("授权以 security-scoped bookmark 保存，重启 App 后仍可访问。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.text3)
            }
        }
    }

    private func testSection(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                runTest()
            } label: {
                HStack(spacing: 8) {
                    if testing {
                        ProgressView()
                            .scaleEffect(0.8)
                    } else {
                        Image(systemName: testOK ? "checkmark.circle.fill" : "waveform.path.ecg")
                    }
                    Text(testing ? "正在测试连接…" : (testOK ? "测试通过，可保存" : "测试连接"))
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(testOK ? p.ok : p.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accentTint))
            }
            .buttonStyle(.plain)
            .disabled(testing)
            if let testMessage, !testMessage.isEmpty {
                Text(testMessage)
                    .font(.system(size: 12.5))
                    .foregroundStyle(testOK ? p.ok : p.err)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func footer(_ p: ThemePalette) -> some View {
        HStack(spacing: 10) {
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
            Button {
                save()
            } label: {
                Text(editing == nil ? "保存并进入" : "保存修改")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: Theme.rSm, style: .continuous).fill(p.accent))
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .opacity(canSave ? 1 : 0.45)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(p.bg.ignoresSafeArea(edges: .bottom))
    }

    // MARK: - 逻辑

    private func resetTest() {
        testOK = false
        testMessage = nil
    }

    private var canSave: Bool {
        guard testOK else { return false }
        let s = draftSource()
        switch kind {
        case .quark: return (s.cookie ?? "").isEmpty == false
        case .webdav: return (s.base ?? "").isEmpty == false
        case .local: return (s.bookmark ?? "").isEmpty == false
        }
    }

    private func draftSource() -> Source {
        var s = Source(id: editing?.id ?? Source.newId(), type: kind, name: "")
        s.treeUri = editing?.treeUri
        s.documentId = editing?.documentId
        s.treeName = editing?.treeName
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .quark:
            s.cookie = Source.normalizeCookie(cookie)
            s.name = trimmedName.isEmpty ? "夸克网盘" : trimmedName
        case .webdav:
            s.base = Source.normalizeWebDAVBase(base)
            s.user = user
            s.pass = pass
            s.name = trimmedName.isEmpty ? "WebDAV" : trimmedName
        case .local:
            s.bookmark = bookmark
            let fallback = folderName.isEmpty ? "本地文件夹" : folderName
            s.name = trimmedName.isEmpty ? fallback : trimmedName
        }
        return s
    }

    private func runTest() {
        guard !testing else { return }
        let s = draftSource()
        let missing: String?
        switch kind {
        case .quark:
            missing = (s.cookie ?? "").isEmpty ? "请先粘贴 Cookie" : nil
        case .webdav:
            missing = (s.base ?? "").isEmpty ? "请先填写 WebDAV 地址" : nil
        case .local:
            missing = (s.bookmark ?? "").isEmpty ? "请先选择文件夹" : nil
        }
        if let missing {
            testOK = false
            testMessage = missing
            return
        }
        testing = true
        testMessage = nil
        testOK = false
        Task {
            do {
                let message = try await env.resolver.check(source: s)
                testMessage = message
                testOK = true
            } catch {
                testMessage = error.localizedDescription
                testOK = false
            }
            testing = false
        }
    }

    private func save() {
        guard canSave else { return }
        let s = draftSource()
        if editing == nil {
            store.addSource(s)
        } else {
            store.updateSource(s)
        }
        env.toasts.show(editing == nil ? "已添加来源「\(s.name)」" : "已保存来源「\(s.name)」")
        onSaved(s)
        dismiss()
    }

    private func deleteCurrent() {
        guard let editing else { return }
        let isPlayingThis = player.currentSource?.id == editing.id && (player.state.ready || player.state.playing || player.state.prep)
        if editing.type == .local && isPlayingThis {
            testOK = false
            testMessage = "正在播放这个本地来源，先停掉或切换到别的来源再删除"
            return
        }
        if player.currentSource?.id == editing.id {
            player.stop()
        }
        store.removeSource(id: editing.id)
        env.toasts.show("已删除来源「\(editing.name)」")
        dismiss()
    }

    private func handlePicked(_ url: URL) {
        guard let data = LocalFolderClient.makeBookmark(for: url) else {
            testOK = false
            testMessage = "无法保存文件夹授权，请重新选择"
            return
        }
        bookmark = data
        folderName = url.lastPathComponent
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            name = url.lastPathComponent
        }
        resetTest()
    }
}

/// UIDocumentPicker 文件夹选择（iOS 的 SAF 对应物）。
struct FolderPickerView: UIViewControllerRepresentable {
    var onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder], asCopy: false)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let parent: FolderPickerView

        init(_ parent: FolderPickerView) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first {
                parent.onPick(url)
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {}
    }
}
