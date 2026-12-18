import SwiftUI
import UIKit
import AVKit

/// 原生 AirPlay 路由按钮（AVRoutePickerView 包装）。
@MainActor
struct AirPlayRouteButton: View {
    var tint: Color = .primary

    var body: some View {
        AirPlayRouteRepresentable(tint: UIColor(tint))
            .frame(width: 44, height: 44)
            .accessibilityLabel("AirPlay 输出设备")
    }
}

private struct AirPlayRouteRepresentable: UIViewRepresentable {
    let tint: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.backgroundColor = .clear
        view.tintColor = tint
        view.activeTintColor = tint
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tint
        uiView.activeTintColor = tint
    }
}
