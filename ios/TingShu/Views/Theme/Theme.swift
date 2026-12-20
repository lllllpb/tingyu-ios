import SwiftUI
import Foundation

/// 小小书房 / LISTENING ROOM 色板（1:1 对齐原版 style.css 的 :root 与 [data-theme="dark"]）。
struct ThemePalette {
    let scheme: ColorScheme
    let bg: Color
    let bgSoft: Color
    let card: Color
    let card2: Color
    let line: Color
    let line2: Color
    let text: Color
    let text2: Color
    let text3: Color
    let accent: Color
    let onAccent: Color
    let ok: Color
    let err: Color
    let accentTint: Color
    let accentTint2: Color
    /// 页面顶部浅色渐变起点（参考图浅色顶部渐变方向）。
    let topWash: Color

    var shadowSoft: Color {
        scheme == .dark ? Color.black.opacity(0.35) : Color(hex: 0x1C2A22).opacity(0.10)
    }

    var shadowBook: Color {
        scheme == .dark ? Color.black.opacity(0.55) : Color(hex: 0x1C2A22).opacity(0.22)
    }

    var shadowMini: Color {
        scheme == .dark ? Color.black.opacity(0.45) : Color(hex: 0x1C2A22).opacity(0.14)
    }
}

enum Theme {
    static let rLg: CGFloat = 24
    static let rMd: CGFloat = 18
    static let rSm: CGFloat = 12

    static let light = ThemePalette(
        scheme: .light,
        bg: Color(hex: 0xF5F5F7),
        bgSoft: Color(hex: 0xECECF0),
        card: Color(hex: 0xFFFFFF),
        card2: Color(hex: 0xF2F2F7),
        line: Color(hex: 0xE5E5EA),
        line2: Color(hex: 0xC7C7CC),
        text: Color(hex: 0x1C1C1E),
        text2: Color(hex: 0x636366),
        text3: Color(hex: 0x8E8E93),
        accent: Color(hex: 0x244D3D),
        onAccent: Color(hex: 0xFFFFFF),
        ok: Color(hex: 0x2E7D4F),
        err: Color(hex: 0xC0392B),
        accentTint: Color(hex: 0x244D3D).opacity(0.08),
        accentTint2: Color(hex: 0x244D3D).opacity(0.14),
        topWash: Color(hex: 0xE8F0E9)
    )

    static let dark = ThemePalette(
        scheme: .dark,
        bg: Color(hex: 0x111914),
        bgSoft: Color(hex: 0x0D1410),
        card: Color(hex: 0x1B261E),
        card2: Color(hex: 0x26332A),
        line: Color(hex: 0x2A372D),
        line2: Color(hex: 0x3C4A3F),
        text: Color(hex: 0xE9EEE5),
        text2: Color(hex: 0xA2B2A1),
        text3: Color(hex: 0x829682),
        accent: Color(hex: 0xBFD4A4),
        onAccent: Color(hex: 0x1A2C20),
        ok: Color(hex: 0x7FBD93),
        err: Color(hex: 0xE28080),
        accentTint: Color(hex: 0xBFD4A4).opacity(0.10),
        accentTint2: Color(hex: 0xBFD4A4).opacity(0.16),
        topWash: Color(hex: 0x1A251D)
    )

    static func palette(_ scheme: ColorScheme) -> ThemePalette {
        scheme == .dark ? dark : light
    }

    /// 页面背景：原线性渐变 + 2 个静态大号色斑（让清玻璃有内容可弯，不做动画）。
    static func pageBackground(_ p: ThemePalette) -> some View {
        ZStack {
            LinearGradient(
                colors: [p.topWash, p.bg, p.bg],
                startPoint: .top,
                endPoint: .bottom
            )
            // 固定尺寸色斑靠边对齐、中心渐隐，不随屏幕尺寸量测。
            RadialGradient(
                colors: [p.accent.opacity(p.scheme == .dark ? 0.12 : 0.10), Color.clear],
                center: .center,
                startRadius: 0,
                endRadius: 230
            )
            .frame(width: 460, height: 460)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .offset(x: -40, y: 20)

            RadialGradient(
                colors: [
                    Color(hex: p.scheme == .dark ? 0x1E2A22 : 0xF3E7D3).opacity(p.scheme == .dark ? 0.6 : 0.55),
                    Color.clear
                ],
                center: .center,
                startRadius: 0,
                endRadius: 280
            )
            .frame(width: 560, height: 560)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .offset(x: -120)
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

/// 文本格式化（播放时间 / 缓存大小 / 倍速）。
enum TSFormat {
    static func mmss(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
    }

    static func speed(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.append("0") }
        return text + "×"
    }
}
