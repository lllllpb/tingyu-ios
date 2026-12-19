import SwiftUI

/// 自绘悬浮胶囊底栏（书架 / 书库）：毛玻璃 + 细描边 + 柔和阴影，
/// 选中项背后用 matchedGeometryEffect 切白色高亮块。
@MainActor
struct FloatingTabBar: View {
    @Binding var selection: Int
    @Environment(\.colorScheme) private var scheme
    @Namespace private var highlight

    private let items: [(tag: Int, title: String, icon: String)] = [
        (0, "书架", "books.vertical.fill"),
        (1, "书库", "folder.fill")
    ]

    var body: some View {
        let p = Theme.palette(scheme)
        HStack(spacing: 4) {
            ForEach(items, id: \.tag) { item in
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selection = item.tag }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.icon)
                            .font(.system(size: 14, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 13, weight: selection == item.tag ? .semibold : .medium))
                    }
                    .foregroundStyle(selection == item.tag ? p.text : p.text2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background {
                        if selection == item.tag {
                            Capsule().fill(p.card)
                                .matchedGeometryEffect(id: "tab-highlight", in: highlight)
                                .shadow(color: p.shadowSoft, radius: 6, x: 0, y: 3)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selection == item.tag ? .isSelected : [])
            }
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(p.line.opacity(0.9), lineWidth: 1))
        .shadow(color: p.shadowMini, radius: 18, x: 0, y: 8)
        .padding(.horizontal, 30)
        .padding(.bottom, 6)
    }
}
