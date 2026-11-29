import SwiftUI
import UIKit
import WebKit

struct DSHWebView: UIViewRepresentable {
    @ObservedObject var store: ConnectionStore
    let url: URL?
    let loadToken: UUID
    let nativeBarMode: String

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store)
    }

    func makeUIView(context: Context) -> WKWebView {
        let contentController = WKUserContentController()
        let proxy = WeakScriptMessageHandler(target: context.coordinator)
        contentController.add(proxy, name: "dshBridge")
        contentController.addUserScript(
            WKUserScript(source: DSHBridgeScript.earlySource, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        contentController.addUserScript(
            WKUserScript(source: DSHBridgeScript.mainSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        )

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = store.bridge.backgroundColor
        webView.scrollView.backgroundColor = store.bridge.backgroundColor
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.bounces = false
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.delegate = context.coordinator
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }

        context.coordinator.attach(webView: webView)
        if let url {
            context.coordinator.lastLoadedToken = loadToken
            let cacheTypes: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
            WKWebsiteDataStore.default().removeData(ofTypes: cacheTypes, modifiedSince: .distantPast) {
                webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
            }
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let bg = store.bridge.backgroundColor
        if webView.backgroundColor != bg {
            webView.backgroundColor = bg
            webView.scrollView.backgroundColor = bg
        }
        if context.coordinator.lastBarMode != nativeBarMode {
            context.coordinator.syncBarMode(nativeBarMode)
        }
        if let url, context.coordinator.lastLoadedToken != loadToken {
            context.coordinator.lastLoadedToken = loadToken
            webView.load(URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData))
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "dshBridge")
        uiView.scrollView.delegate = nil
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, UIScrollViewDelegate {
        private let store: ConnectionStore
        private weak var webView: WKWebView?
        private var pendingDownloadURL: URL?
        private var keyboardObservers: [NSObjectProtocol] = []
        private var lastKeyboardOverlap: CGFloat = 0
        private var lastKeyboardDurationMs: Double = 250
        private var lastKeyboardTimingFunction = "cubic-bezier(0.32, 0.72, 0, 1)"
        var lastLoadedToken: UUID?
        var lastBarMode: String = ""

        init(store: ConnectionStore) {
            self.store = store
            super.init()
        }

        deinit {
            for observer in keyboardObservers {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func attach(webView: WKWebView) {
            detach()
            self.webView = webView
            keyboardObservers = [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                    MainActor.assumeIsolated {
                        self?.keyboardFrameChanged(notification)
                    }
                }
            }
            store.onInvokeAction = { [weak self] action in
                self?.invoke(action)
            }
            store.onSyncBarMode = { [weak self] mode in
                self?.syncBarMode(mode)
            }
        }

        func detach() {
            for observer in keyboardObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            keyboardObservers.removeAll()
            webView = nil
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if scrollView.contentOffset != .zero {
                scrollView.setContentOffset(.zero, animated: false)
            }
        }

        private func keyboardFrameChanged(_ notification: Notification) {
            guard let webView, webView.window != nil else { return }
            let info = notification.userInfo
            let overlap: CGFloat
            if notification.name == UIResponder.keyboardWillHideNotification {
                overlap = 0
            } else {
                guard let endFrame = info?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let convertedEnd = webView.convert(endFrame, from: nil)
                overlap = max(0, webView.bounds.maxY - convertedEnd.minY)
            }
            guard abs(overlap - lastKeyboardOverlap) >= 0.5 else { return }
            lastKeyboardOverlap = overlap
            lastKeyboardDurationMs = (info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25) * 1000
            switch info?[UIResponder.keyboardAnimationCurveUserInfoKey] as? Int {
            case UIView.AnimationCurve.easeInOut.rawValue: lastKeyboardTimingFunction = "ease-in-out"
            case UIView.AnimationCurve.easeIn.rawValue: lastKeyboardTimingFunction = "ease-in"
            case UIView.AnimationCurve.easeOut.rawValue: lastKeyboardTimingFunction = "ease-out"
            case UIView.AnimationCurve.linear.rawValue: lastKeyboardTimingFunction = "linear"
            default: lastKeyboardTimingFunction = "cubic-bezier(0.32, 0.72, 0, 1)" // UIKit keyboard curve 7
            }
            syncKeyboard()
        }

        private func syncKeyboard() {
            let js = """
                (() => {
                    const root = document.documentElement;
                    if (!root) return;
                    const overlap = \(lastKeyboardOverlap);
                    const durationMs = \(lastKeyboardDurationMs);
                    root.style.setProperty('--dsh-ios-kb-ease', '\(lastKeyboardTimingFunction)');
                    if (window.__dshNativeBridge?.setKeyboard) {
                        window.__dshNativeBridge.setKeyboard(overlap, durationMs);
                    } else {
                        root.style.setProperty('--dsh-ios-kb', overlap + 'px');
                        root.style.setProperty('--dsh-ios-kb-dur', durationMs + 'ms');
                        root.setAttribute('data-dsh-ios-kb', overlap > 0 ? '1' : '0');
                    }
                })();
                """
            webView?.evaluateJavaScript(js, completionHandler: nil)
        }

        func syncBarMode(_ mode: String) {
            lastBarMode = mode
            let escaped = mode == "vertical" ? "vertical" : "horizontal"
            let js = "document.documentElement.setAttribute('data-dsh-native-bar','\(escaped)');window.__dshNativeBridge&&window.__dshNativeBridge.setBarMode('\(escaped)');"
            webView?.evaluateJavaScript(js, completionHandler: nil)
        }

        func invoke(_ action: NativeAction) {
            guard let webView else { return }
            switch action {
            case .toggleSidebar:
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('toggleSidebar')", completionHandler: nil)
            case .newSession:
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('newSession')", completionHandler: nil)
            case .openModelPicker:
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('openModelPicker')", completionHandler: nil)
            case .openPermissionPicker:
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('openPermissionPicker')", completionHandler: nil)
            case .openAttach:
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('openAttach')", completionHandler: nil)
            case .openCostDetail:
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('openCostDetail')", completionHandler: nil)
            case .openNavItem(let label):
                guard let data = try? JSONEncoder().encode(label) else { return }
                let encodedLabel = String(decoding: data, as: UTF8.self)
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('openNavItem', \(encodedLabel))", completionHandler: nil)
            case .selectTab(let index):
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('selectTab', \(index))", completionHandler: nil)
            case .toggleRightbar:
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('toggleRightbar')", completionHandler: nil)
            case .toggleSplit:
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('toggleSplit')", completionHandler: nil)
            case .openMoreActions:
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('openMoreActions')", completionHandler: nil)
            case .openMoreViews:
                webView.evaluateJavaScript("window.__dshNativeBridge?.invoke('openMoreViews')", completionHandler: nil)
            case .reload:
                let cacheTypes: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
                WKWebsiteDataStore.default().removeData(ofTypes: cacheTypes, modifiedSince: .distantPast) { [weak webView, weak store] in
                    guard let webView else { return }
                    if webView.url != nil {
                        webView.reloadFromOrigin()
                    } else if let url = store?.pendingLoadURL {
                        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
                    }
                }
            }
        }

        // MARK: WKScriptMessageHandler

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "dshBridge",
                  let body = message.body as? [String: Any],
                  let type = body["type"] as? String else {
                return
            }
            switch type {
            case "openSettings":
                store.showSetupSheet = true
            case "state":
                if let payload = body["payload"] as? [String: Any] {
                    store.applyBridgePayload(payload)
                    #if DEBUG
                    if let diag = payload["diag"] as? [String: Any] {
                        let wf = webView?.frame ?? .zero
                        let wsa = webView?.safeAreaInsets ?? .zero
                        let full: [String: Any] = [
                            "wvFrame": ["x": wf.origin.x, "y": wf.origin.y, "w": wf.size.width, "h": wf.size.height],
                            "wvSafe": ["t": wsa.top, "l": wsa.left, "b": wsa.bottom, "r": wsa.right],
                            "barMode": store.nativeBarMode,
                            "bridge": [
                                "inConversation": store.bridge.inConversation,
                                "title": store.bridge.title,
                                "hasDrawerOpener": store.bridge.hasDrawerOpener,
                                "drawerOpen": store.bridge.drawerOpen,
                                "hasRightbar": store.bridge.hasRightbar,
                                "rightbarOpen": store.bridge.rightbarOpen,
                                "hasSplit": store.bridge.hasSplit,
                                "hasMoreActions": store.bridge.hasMoreActions,
                                "tabs": store.bridge.tabs.map { ["title": $0.title, "selected": $0.selected] }
                            ],
                            "web": diag
                        ]
                        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
                           let data = try? JSONSerialization.data(withJSONObject: full, options: [.prettyPrinted, .sortedKeys]) {
                            try? data.write(to: docs.appendingPathComponent("dsh-diag.json"), options: .atomic)
                        }
                    }
                    #endif
                }
            default:
                break
            }
        }

        // MARK: WKNavigationDelegate

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            store.isLoading = true
            store.lastError = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            store.isLoading = false
            syncBarMode(store.nativeBarMode)
            syncKeyboard()
            webView.evaluateJavaScript("window.__dshNativeBridge?.syncNow()", completionHandler: nil)
            #if DEBUG
            if let js = UserDefaults.standard.string(forKey: "dsh.debug.js"), !js.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak webView] in
                    webView?.evaluateJavaScript(js) { result, error in
                        var out: [String: Any] = ["ok": error == nil]
                        if let result { out["result"] = String(describing: result) }
                        if let error { out["error"] = error.localizedDescription }
                        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
                           let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted]) {
                            try? data.write(to: docs.appendingPathComponent("dsh-eval.json"), options: .atomic)
                        }
                    }
                }
            }
            #endif
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            store.isLoading = false
            store.lastError = error.localizedDescription
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            store.isLoading = false
            store.lastError = error.localizedDescription
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download)
                return
            }
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                if isSameOrigin(url, as: webView.url) {
                    webView.load(URLRequest(url: url))
                } else {
                    UIApplication.shared.open(url)
                }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        // MARK: WKDownloadDelegate

        func download(
            _ download: WKDownload,
            decideDestinationUsing response: URLResponse,
            suggestedFilename: String,
            completionHandler: @escaping (URL?) -> Void
        ) {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsh-downloads", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(suggestedFilename.isEmpty ? "download" : suggestedFilename)
            try? FileManager.default.removeItem(at: dest)
            pendingDownloadURL = dest
            completionHandler(dest)
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let fileURL = pendingDownloadURL else { return }
            pendingDownloadURL = nil
            presentShareSheet(for: fileURL)
        }

        // MARK: WKUIDelegate

        func webView(
            _ webView: WKWebView,
            requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo,
            type: WKMediaCaptureType,
            decisionHandler: @escaping (WKPermissionDecision) -> Void
        ) {
            decisionHandler(.grant)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
            topPresenter()?.present(alert, animated: true) ?? completionHandler()
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
            topPresenter()?.present(alert, animated: true) ?? completionHandler(false)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptTextInputPanelWithPrompt prompt: String,
            defaultText: String?,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (String?) -> Void
        ) {
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
                completionHandler(alert.textFields?.first?.text)
            })
            topPresenter()?.present(alert, animated: true) ?? completionHandler(nil)
        }

        private func isSameOrigin(_ a: URL, as b: URL?) -> Bool {
            guard let b else { return false }
            return a.scheme?.lowercased() == b.scheme?.lowercased()
                && a.host?.lowercased() == b.host?.lowercased()
                && a.port == b.port
        }

        private func topPresenter() -> UIViewController? {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let root = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController
                ?? scenes.first?.keyWindow?.rootViewController
            var current = root
            while let presented = current?.presentedViewController {
                current = presented
            }
            return current
        }

        private func presentShareSheet(for url: URL) {
            guard let presenter = topPresenter() else { return }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let pop = sheet.popoverPresentationController {
                pop.sourceView = presenter.view
                pop.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            }
            presenter.present(sheet, animated: true)
        }
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?
    init(target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
