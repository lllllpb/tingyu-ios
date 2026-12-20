import SwiftUI

/// 听屿「Liquid Glass」设计系统（对照 liquidglass.onemorethink.dev 的玻璃语言，纯 SwiftUI、iOS 16 可用）。
/// 玻璃只给控件与浮层（底栏、迷你条、Toast、按钮、滑块、胶囊标签、Hero 卡）；列表行保持纯色。

enum GlassShape {
    case capsule
    case circle
    case rounded(CGFloat)

    var shape: GlassShapePath { GlassShapePath(kind: self) }
}

/// 把三种常用轮廓收拢成一个可 inset 的 Shape，供 `fill` / `strokeBorder` 统一使用。
struct GlassShapePath: InsettableShape {
    let kind: GlassShape
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        switch kind {
        case .capsule:
            return Capsule(style: .continuous).path(in: r)
        case .circle:
            return Circle().path(in: r)
        case .rounded(let radius):
            return RoundedRectangle(cornerRadius: max(0, radius - insetAmount), style: .continuous).path(in: r)
        }
    }

    func inset(by amount: CGFloat) -> GlassShapePath {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

enum GlassElevation {
    case none
    case chrome
    case floating
    case card
}

/// 站点口径的玻璃基元（染色 / rim / 顶部高光 / 投影）。
enum Glass {
    /// 浅色白 tint；深色 0x1B261E 并按站点 +0.18 加深。
    static func tintColor(_ tint: Double, scheme: ColorScheme) -> Color {
        guard tint > 0 else { return .clear }
        if scheme == .dark {
            return Color(hex: 0x1B261E).opacity(min(1, tint + 0.18))
        }
        return Color.white.opacity(min(1, tint))
    }

    /// 边缘 rim：浅色 白→line 不加深线；深色 1px 白 hairline。
    static func rimGradient(palette: ThemePalette, scheme: ColorScheme) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [Color.white.opacity(0.30), Color.white.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [Color.white.opacity(0.75), palette.line.opacity(0.9)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// 顶部镜面高光（0.6pt 描边 + 0.4 模糊，不改命中区域）。
    static func sheenGradient(scheme: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(scheme == .dark ? 0.28 : 0.55), Color.white.opacity(0)],
            startPoint: .top,
            endPoint: .center
        )
    }

    /// 投影规格：chrome=shadowMini(10,4) / floating=shadowSoft(16,8) / card=shadowBook(22,10)。
    static func shadowSpec(_ elevation: GlassElevation, palette: ThemePalette) -> (color: Color, radius: CGFloat, y: CGFloat) {
        switch elevation {
        case .none: return (.clear, 0, 0)
        case .chrome: return (palette.shadowMini, 10, 4)
        case .floating: return (palette.shadowSoft, 16, 8)
        case .card: return (palette.shadowBook, 22, 10)
        }
    }
}

extension View {
    /// 站点玻璃表面：ultraThinMaterial 底 → 染色 → rim → 顶部高光 → 柔和投影。
    func glassSurface(_ shape: GlassShape = .capsule,
                      palette: ThemePalette,
                      scheme: ColorScheme,
                      tint: Double = 0.42,
                      elevation: GlassElevation = .floating) -> some View {
        let s = shape.shape
        let shadow = Glass.shadowSpec(elevation, palette: palette)
        return self
            .background {
                ZStack {
                    s.fill(.ultraThinMaterial)
                    if tint > 0 {
                        s.fill(Glass.tintColor(tint, scheme: scheme))
                    }
                }
            }
            .overlay { s.strokeBorder(Glass.rimGradient(palette: palette, scheme: scheme), lineWidth: 1) }
            .overlay { s.strokeBorder(Glass.sheenGradient(scheme: scheme), lineWidth: 0.6).blur(radius: 0.4) }
            .shadow(color: shadow.color, radius: shadow.radius, x: 0, y: shadow.y)
    }

    /// accent 渐变 tinted 玻璃（主按钮 / 播放键）：accent 渐变 + 轻 rim 高光 + 投影。
    func glassAccent(_ shape: GlassShape = .capsule,
                     palette: ThemePalette,
                     scheme: ColorScheme,
                     elevation: GlassElevation = .card) -> some View {
        let s = shape.shape
        let shadow = Glass.shadowSpec(elevation, palette: palette)
        return self
            .background {
                s.fill(
                    LinearGradient(
                        colors: [palette.accent, palette.accent.opacity(0.82)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .overlay {
                s.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.55), Color.white.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            }
            .overlay {
                s.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.45), Color.white.opacity(0)],
                        startPoint: .top,
                        endPoint: .center
                    ),
                    lineWidth: 0.6
                )
                .blur(radius: 0.4)
            }
            .shadow(color: shadow.color, radius: shadow.radius, x: 0, y: shadow.y)
    }
}

/// 按压缩放 swell：`.spring(response: 0.22, dampingFraction: 0.7)`，disabled / 减弱动态效果时不动画。
struct GlassPressStyle: ButtonStyle {
    var scale: CGFloat = 1.03
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && isEnabled ? scale : 1)
            .animation(
                reduceMotion || !isEnabled ? nil : .spring(response: 0.22, dampingFraction: 0.7),
                value: configuration.isPressed
            )
    }
}
