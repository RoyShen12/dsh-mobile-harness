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
        webView.scrollView.bounces = true
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }

        context.coordinator.attach(webView: webView)
        if let url {
            context.coordinator.lastLoadedToken = loadToken
            webView.load(URLRequest(url: url))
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
            webView.load(URLRequest(url: url))
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "dshBridge")
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        private let store: ConnectionStore
        private weak var webView: WKWebView?
        private var pendingDownloadURL: URL?
        var lastLoadedToken: UUID?
        var lastBarMode: String = ""

        init(store: ConnectionStore) {
            self.store = store
            super.init()
        }

        func attach(webView: WKWebView) {
            self.webView = webView
            store.onInvokeAction = { [weak self] action in
                self?.invoke(action)
            }
            store.onSyncBarMode = { [weak self] mode in
                self?.syncBarMode(mode)
            }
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
                if webView.url != nil {
                    webView.reload()
                } else if let url = store.pendingLoadURL {
                    webView.load(URLRequest(url: url))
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
            webView.evaluateJavaScript("window.__dshNativeBridge?.syncNow()", completionHandler: nil)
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
