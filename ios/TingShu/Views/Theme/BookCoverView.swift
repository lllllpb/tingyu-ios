import SwiftUI

/// 封面：有图（内存/磁盘缓存）显示图，否则回退 6 套配色哈希的矢量书封。
/// 对应原版 `bookArt()` SVG 与 `error` 回退逻辑。
@MainActor
struct BookCoverView: View {
    let title: String
    let coverURL: String?
    var cornerRadius: CGFloat = Theme.rSm
    /// 书封宽高比（默认 1:1；书架卡片传 2/3）。
    var coverAspectRatio: CGFloat = 1

    @EnvironmentObject private var covers: CoverLoader
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Color.clear
            .aspectRatio(coverAspectRatio, contentMode: .fit)
            .overlay(
                ZStack {
                    if let url = coverURL, !url.isEmpty, let image = covers.image(for: url) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        BookArtView(title: title, scheme: scheme)
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: coverURL ?? "") {
                if let url = coverURL, !url.isEmpty {
                    covers.load(coverURL: url)
                }
            }
    }
}

/// 矢量书封：哈希选 6 套配色 + 两行书名 + 波浪山形 + AUDIOBOOK。
@MainActor
struct BookArtView: View {
    let title: String
    let scheme: ColorScheme

    var body: some View {
        let palette = BookArt.palette(for: title, scheme: scheme)
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)
            let unit = min(w, h)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [palette.top, palette.bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                WavyMountainShape()
                    .fill(palette.wave.opacity(0.30))
                    .frame(width: w, height: h * 0.5)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                Rectangle()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: max(1, w * 0.012))
                    .padding(.leading, w * 0.055)
                VStack(alignment: .leading, spacing: unit * 0.02) {
                    Text(BookArt.displayTitle(title))
                        .font(.system(size: unit * 0.155, weight: .heavy, design: .serif))
                        .foregroundStyle(palette.text)
                        .lineLimit(2)
                        .minimumScaleFactor(0.45)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Text("AUDIOBOOK")
                        .font(.system(size: max(6, unit * 0.052), weight: .semibold, design: .rounded))
                        .tracking(max(1, unit * 0.012))
                        .foregroundStyle(palette.text.opacity(0.72))
                }
                .padding(.leading, w * 0.13)
                .padding(.trailing, w * 0.10)
                .padding(.top, h * 0.11)
                .padding(.bottom, h * 0.09)
            }
        }
    }
}

struct WavyMountainShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        path.move(to: CGPoint(x: 0, y: h))
        path.addCurve(
            to: CGPoint(x: w * 0.35, y: h * 0.34),
            control1: CGPoint(x: w * 0.08, y: h * 0.72),
            control2: CGPoint(x: w * 0.22, y: h * 0.30)
        )
        path.addCurve(
            to: CGPoint(x: w * 0.68, y: h * 0.55),
            control1: CGPoint(x: w * 0.45, y: h * 0.36),
            control2: CGPoint(x: w * 0.58, y: h * 0.74)
        )
        path.addCurve(
            to: CGPoint(x: w, y: h * 0.22),
            control1: CGPoint(x: w * 0.78, y: h * 0.42),
            control2: CGPoint(x: w * 0.90, y: h * 0.20)
        )
        path.addLine(to: CGPoint(x: w, y: h))
        path.closeSubpath()
        return path
    }
}

struct BookArtPalette {
    let top: Color
    let bottom: Color
    let text: Color
    let wave: Color
}

enum BookArt {
    private struct Pair {
        let light: BookArtPalette
        let dark: BookArtPalette
    }

    private static let pairs: [Pair] = [
        Pair(
            light: BookArtPalette(top: Color(hex: 0x2E5D49), bottom: Color(hex: 0x1F4034), text: Color(hex: 0xF4F0DF), wave: Color(hex: 0xBFD4A4)),
            dark: BookArtPalette(top: Color(hex: 0x2A4F40), bottom: Color(hex: 0x182F26), text: Color(hex: 0xE9EEE5), wave: Color(hex: 0x9FBF8A))
        ),
        Pair(
            light: BookArtPalette(top: Color(hex: 0xB4673E), bottom: Color(hex: 0x8A4526), text: Color(hex: 0xFFF3E2), wave: Color(hex: 0xF1C79A)),
            dark: BookArtPalette(top: Color(hex: 0x8C4E30), bottom: Color(hex: 0x5E2F18), text: Color(hex: 0xFFF3E2), wave: Color(hex: 0xD6A271))
        ),
        Pair(
            light: BookArtPalette(top: Color(hex: 0x3E6277), bottom: Color(hex: 0x28485B), text: Color(hex: 0xEEF5F6), wave: Color(hex: 0xBFD8E0)),
            dark: BookArtPalette(top: Color(hex: 0x35566A), bottom: Color(hex: 0x1C303D), text: Color(hex: 0xE6F0F2), wave: Color(hex: 0x9DBAC5))
        ),
        Pair(
            light: BookArtPalette(top: Color(hex: 0x6A4A6E), bottom: Color(hex: 0x47304C), text: Color(hex: 0xF6EAF3), wave: Color(hex: 0xE0C2DE)),
            dark: BookArtPalette(top: Color(hex: 0x55395A), bottom: Color(hex: 0x312037), text: Color(hex: 0xF3E7F0), wave: Color(hex: 0xC7A6C4))
        ),
        Pair(
            light: BookArtPalette(top: Color(hex: 0xA1803D), bottom: Color(hex: 0x74591F), text: Color(hex: 0xFFF6DF), wave: Color(hex: 0xF0D79B)),
            dark: BookArtPalette(top: Color(hex: 0x7C6230), bottom: Color(hex: 0x4D3911), text: Color(hex: 0xFFF4D8), wave: Color(hex: 0xD2B878))
        ),
        Pair(
            light: BookArtPalette(top: Color(hex: 0x2F6863), bottom: Color(hex: 0x1C4643), text: Color(hex: 0xEAF7F4), wave: Color(hex: 0xA9DAD2)),
            dark: BookArtPalette(top: Color(hex: 0x2A5B57), bottom: Color(hex: 0x143230), text: Color(hex: 0xE4F4F1), wave: Color(hex: 0x8CC2BA))
        )
    ]

    /// FNV-1a：跨启动稳定（Swift `hashValue` 每次启动随机，不能用来选配色）。
    static func stableHash(_ text: String) -> UInt32 {
        var hash: UInt32 = 2166136261
        for scalar in text.unicodeScalars {
            hash = (hash ^ UInt32(scalar.value)) &* 16777619
        }
        return hash
    }

    static func index(for title: String) -> Int {
        let key = title.isEmpty ? "听屿" : title
        return Int(stableHash(key) % UInt32(pairs.count))
    }

    static func palette(for title: String, scheme: ColorScheme) -> BookArtPalette {
        let pair = pairs[index(for: title)]
        return scheme == .dark ? pair.dark : pair.light
    }

    static func displayTitle(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let dot = text.lastIndex(of: "."), text.distance(from: dot, to: text.endIndex) <= 5 {
            text = String(text[..<dot])
        }
        if text.isEmpty { text = "听屿" }
        return String(text.prefix(28))
    }
}

/// 三柱均衡器动画（对应原版 `eq` 动画）；reduce motion 时只显示静止三柱。
@MainActor
struct EQBarsView: View {
    var color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animating = false

    private let heights: [CGFloat] = [11, 16, 8]

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(0..<heights.count, id: \.self) { index in
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: animating ? heights[index] : 4)
                    .animation(
                        reduceMotion ? nil : .easeInOut(duration: 0.42 + Double(index) * 0.11).repeatForever(autoreverses: true),
                        value: animating
                    )
            }
        }
        .frame(width: 14, height: 18, alignment: .bottom)
        .onAppear { animating = true }
    }
}
