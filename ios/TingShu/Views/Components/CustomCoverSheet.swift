import SwiftUI
import PhotosUI

/// 阶段 E：自定义封面入口（从相册选择 / 输入图片链接 / 恢复自动刮削）。
/// 相册使用系统 `PhotosPicker`（进程外，无需往 Info.plist 加相册权限键）。
@MainActor
struct CustomCoverSheet: View {
    let book: Book

    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var pickerItem: PhotosPickerItem?
    @State private var urlText = ""
    @State private var loadingPhoto = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    BookCoverView(
                        title: book.displayTitle,
                        coverURL: book.coverURL.isEmpty ? nil : book.coverURL,
                        cornerRadius: 10,
                        coverAspectRatio: 2.0 / 3.0
                    )
                    .frame(width: 64, height: 96)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.displayTitle)
                            .font(.system(size: 16, weight: .bold))
                            .lineLimit(2)
                        Text("当前封面：\(book.coverSource.displayName)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(loadingPhoto ? "正在读取相册…" : "从相册选择图片", systemImage: "photo.on.rectangle")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor.opacity(0.12)))
                }
                .disabled(loadingPhoto)

                VStack(alignment: .leading, spacing: 8) {
                    Text("输入图片链接")
                        .font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 8) {
                        TextField("https://...", text: $urlText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .keyboardType(.URL)
                            .textFieldStyle(.roundedBorder)
                        Button("应用") {
                            let value = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !value.isEmpty else {
                                errorText = "请先输入图片链接"
                                return
                            }
                            env.library.setCustomCoverURL(bookId: book.id, urlString: value)
                            env.player.updateNowPlaying()
                            env.toasts.show("已应用自定义封面链接")
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                Button(role: .destructive) {
                    env.library.clearCustomCoverAndRescrape(bookId: book.id)
                    env.player.updateNowPlaying()
                    env.toasts.show("已恢复自动刮削封面")
                    dismiss()
                } label: {
                    Label("恢复自动刮削", systemImage: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.red.opacity(0.08)))
                }

                Text("自定义封面会锁定，不被自动刮削覆盖；恢复自动刮削后重新按有声书多源链查找。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .navigationTitle("自定义封面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onChange(of: pickerItem) { item in
                guard let item else { return }
                loadingPhoto = true
                errorText = nil
                Task {
                    let data = try? await item.loadTransferable(type: Data.self)
                    loadingPhoto = false
                    if let data, !data.isEmpty {
                        env.library.setCustomCover(bookId: book.id, imageData: data)
                        env.player.updateNowPlaying()
                        env.toasts.show("已设为自定义封面")
                        dismiss()
                    } else {
                        errorText = "读取相册图片失败，请重试"
                    }
                }
            }
        }
    }
}
