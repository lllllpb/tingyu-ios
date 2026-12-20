import SwiftUI

/// 轻量 Toast 中心：任何页面都可以 `toasts.show("...")`。
@MainActor
final class ToastCenter: ObservableObject {
    @Published private(set) var message: String?
    private var hideTask: Task<Void, Never>?

    func show(_ text: String, duration: Double = 2.2) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        message = trimmed
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            let ns = UInt64(max(0.6, duration) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            if Task.isCancelled { return }
            self?.message = nil
        }
    }

    func hide() {
        hideTask?.cancel()
        message = nil
    }
}

@MainActor
struct ToastOverlay: View {
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let p = Theme.palette(scheme)
        ZStack {
            if let message = toasts.message {
                Text(message)
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(p.text)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassSurface(.capsule, palette: p, scheme: scheme, tint: 0.55, elevation: .floating)
                    .padding(.horizontal, 32)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            }
        }
        .padding(.bottom, 104)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.8), value: toasts.message)
        .allowsHitTesting(false)
    }
}
