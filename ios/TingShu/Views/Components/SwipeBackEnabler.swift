import SwiftUI
import UIKit

/// 隐藏自绘导航栏后恢复系统边缘侧滑返回：
/// 在 BookDetail / Browse 根层出现时把 `interactivePopGestureRecognizer` 置回可用，离开恢复。
/// `enabled == false` 时禁用系统 pop（供 BrowseView 在更深目录用自己的左缘手势 goBack()）。
/// 只有位于导航栈顶的页面 coordinator 能接管手势：被覆盖的页面（如浏览页深层的书籍详情）
/// 即使因 SwiftUI 重算再次调用 `updateUIViewController`，也不会把深层设置的禁用状态重新打开。
struct SwipeBackEnabler: UIViewControllerRepresentable {
    var enabled: Bool = true

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> HelperViewController {
        let vc = HelperViewController()
        let coordinator = context.coordinator
        vc.onReady = { [weak coordinator] host in
            Task { @MainActor in
                coordinator?.attach(to: host)
            }
        }
        vc.onWillAppear = { [weak coordinator, weak vc] in
            guard let vc else { return }
            Task { @MainActor in
                coordinator?.activate(from: vc)
            }
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: HelperViewController, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.attach(to: uiViewController)
        context.coordinator.apply()
    }

    static func dismantleUIViewController(_ uiViewController: HelperViewController, coordinator: Coordinator) {
        Task { @MainActor in coordinator.detach(from: uiViewController) }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled = true
        private weak var nav: UINavigationController?
        private weak var host: UIViewController?
        private weak var previousDelegate: UIGestureRecognizerDelegate?
        private var previousEnabled: Bool?

        func attach(to host: UIViewController) {
            self.host = host
            guard nav == nil else { return }
            if let found = Self.findNav(from: host) {
                bind(found)
                return
            }
            scheduleRetry(from: host, attempt: 0)
        }

        /// 该页重新回到导航栈顶：按当前 enabled 重新接管手势。
        func activate(from host: UIViewController) {
            self.host = host
            attach(to: host)
            apply()
        }

        /// SwiftUI 导航宿主尚未挂好时重试（最多 ~0.8s），避免错过边缘手势接管时机。
        private func scheduleRetry(from host: UIViewController, attempt: Int) {
            guard attempt < 8, nav == nil else { return }
            Task { @MainActor [weak self, weak host] in
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, let host, self.nav == nil else { return }
                if let found = Self.findNav(from: host) {
                    self.bind(found)
                } else {
                    self.scheduleRetry(from: host, attempt: attempt + 1)
                }
            }
        }

        private static func findNav(from vc: UIViewController) -> UINavigationController? {
            var cur: UIViewController? = vc
            while let c = cur {
                if let nav = c.navigationController { return nav }
                cur = c.parent
            }
            return nil
        }

        private func bind(_ nav: UINavigationController) {
            self.nav = nav
            apply()
        }

        /// 当前 helper 所属页面是否就是导航栈顶；被覆盖的页面不碰手势状态。
        private var isTopPage: Bool {
            guard let nav, let host else { return false }
            guard let top = nav.topViewController else { return false }
            var cur: UIViewController? = host
            while let c = cur {
                if c === top { return true }
                if c === nav { return false }
                cur = c.parent
            }
            return false
        }

        func apply() {
            guard isTopPage else { return }
            guard let nav, let gesture = nav.interactivePopGestureRecognizer else { return }
            if gesture.delegate !== self {
                previousDelegate = gesture.delegate
                previousEnabled = gesture.isEnabled
                gesture.delegate = self
            }
            gesture.isEnabled = enabled
        }

        func detach(from host: UIViewController) {
            if self.host === host { self.host = nil }
            guard let nav, let gesture = nav.interactivePopGestureRecognizer else {
                self.nav = nil
                return
            }
            // 只有仍由本 coordinator 接管时才恢复，避免误改上层页面的接管状态。
            if gesture.delegate === self {
                gesture.delegate = previousDelegate
                if let previousEnabled { gesture.isEnabled = previousEnabled }
            }
            self.nav = nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled, isTopPage, let nav else { return false }
            return nav.viewControllers.count > 1
        }
    }

    final class HelperViewController: UIViewController {
        var onReady: ((UIViewController) -> Void)?
        var onWillAppear: (() -> Void)?
        private var notified = false

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            onWillAppear?()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            notifyReady()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            notifyReady()
        }

        private func notifyReady() {
            guard !notified else { return }
            notified = true
            onReady?(self)
        }
    }
}
