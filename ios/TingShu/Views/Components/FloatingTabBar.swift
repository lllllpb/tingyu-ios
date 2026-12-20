import SwiftUI
import UIKit

/// 自绘悬浮胶囊底栏（书架 / 书库）：Liquid Glass 外壳 + 选中透镜块（点击/拖动弹簧高亮）。
@MainActor
struct FloatingTabBar: View {
    @Binding var selection: Int
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var highlight
    @State private var barWidth: CGFloat = 0

    private let items: [(tag: Int, title: String, icon: String)] = [
        (0, "书架", "books.vertical.fill"),
        (1, "书库", "folder.fill")
    ]

    private var switchAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)
    }

    var body: some View {
        let p = Theme.palette(scheme)
        HStack(spacing: 4) {
            ForEach(items, id: \.tag) { item in
                let isSelected = selection == item.tag
                Button {
                    select(item.tag)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.icon)
                            .font(.system(size: 14, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? p.text : p.text2)
                    .scaleEffect(isSelected ? 1.06 : 1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(.ultraThinMaterial)
                                .overlay { Capsule().fill(Glass.tintColor(0.55, scheme: scheme)) }
                                .overlay { Capsule().strokeBorder(Glass.rimGradient(palette: p, scheme: scheme), lineWidth: 1) }
                                .matchedGeometryEffect(id: "tab-highlight", in: highlight)
                                .shadow(color: p.shadowSoft, radius: 6, x: 0, y: 3)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .contentShape(Capsule())
        .glassSurface(.capsule, palette: p, scheme: scheme, tint: 0.38, elevation: .floating)
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: TabBarWidthPreferenceKey.self, value: geo.size.width)
            }
        )
        .onPreferenceChange(TabBarWidthPreferenceKey.self) { width in
            barWidth = width
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard barWidth > 0 else { return }
                    // 跨中线切换，透镜块弹簧跟手。
                    select(value.location.x < barWidth / 2 ? 0 : 1)
                }
        )
        .padding(.horizontal, 30)
        .padding(.bottom, 6)
    }

    private func select(_ tag: Int) {
        guard selection != tag else { return }
        withAnimation(switchAnimation) { selection = tag }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

private struct TabBarWidthPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
