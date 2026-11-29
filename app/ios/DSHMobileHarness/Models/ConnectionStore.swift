import SwiftUI
import UIKit

struct BridgeTabItem: Identifiable, Equatable {
    let index: Int
    let title: String
    let selected: Bool
    var id: String { "\(index)-\(title)" }

    var symbolName: String {
        switch title {
        case "对话", "Chat":
            return selected ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right"
        case "轨迹", "Trace", "Timeline":
            return "point.3.connected.trianglepath.dotted"
        case "费用", "Cost", "Bill":
            return selected ? "dollarsign.circle.fill" : "dollarsign.circle"
        default:
            return selected ? "doc.text.fill" : "doc.text"
        }
    }
}

struct BridgeState: Equatable {
    var inConversation: Bool = false
    var title: String = "DSH Remote"
    var hasDrawerOpener: Bool = false
    var hasSidebarToggle: Bool = false
    var drawerOpen: Bool = false
    var hasNewSession: Bool = false
    var modelLabel: String = ""
    var permissionLabel: String = ""
    var costText: String = ""
    var contextText: String = ""
    var hasModelPicker: Bool = false
    var hasPermissionPicker: Bool = false
    var hasAttach: Bool = false
    var hasRightbar: Bool = false
    var rightbarOpen: Bool = false
    var hasSplit: Bool = false
    var splitOpen: Bool = false
    var hasMoreActions: Bool = false
    var hasMoreViews: Bool = false
    var tabs: [BridgeTabItem] = []
    var isDark: Bool = true
    var backgroundHex: String = "#0e1014"

    var backgroundColor: UIColor {
        UIColor(cssColor: backgroundHex) ?? (isDark ? UIColor(red: 0.055, green: 0.063, blue: 0.078, alpha: 1) : .systemBackground)
    }
}

enum NativeAction {
    case toggleSidebar
    case newSession
    case openModelPicker
    case openPermissionPicker
    case openAttach
    case openCostDetail
    case openNavItem(String)
    case selectTab(Int)
    case toggleRightbar
    case toggleSplit
    case openMoreActions
    case openMoreViews
    case reload
}

@MainActor
final class ConnectionStore: ObservableObject {
    private static let urlKey = "dsh.ios.serverURL"
    private static let historyKey = "dsh.ios.serverHistory"

    @Published var serverURLString: String {
        didSet {
            UserDefaults.standard.set(serverURLString, forKey: Self.urlKey)
        }
    }
    @Published var recentURLs: [String] {
        didSet {
            UserDefaults.standard.set(recentURLs, forKey: Self.historyKey)
        }
    }
    @Published var pendingLoadURL: URL?
    @Published var loadToken = UUID()
    @Published var showSetupSheet: Bool = false
    @Published var isLoading: Bool = false
    @Published var lastError: String?
    @Published var bridge = BridgeState()
    @Published var nativeBarMode: String = "horizontal"

    /// Callback installed by DSHWebView to execute actions in the live page.
    var onInvokeAction: ((NativeAction) -> Void)?
    /// Callback installed by DSHWebView to inform the page of bar orientation changes.
    var onSyncBarMode: ((String) -> Void)?

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.urlKey) ?? ""
        let history = UserDefaults.standard.stringArray(forKey: Self.historyKey) ?? []
        self.serverURLString = saved
        self.recentURLs = history
        if let url = Self.normalizedURL(from: saved) {
            self.pendingLoadURL = url
            self.showSetupSheet = false
        } else {
            self.pendingLoadURL = nil
            self.showSetupSheet = true
        }
    }

    func connect(to rawInput: String) -> Bool {
        guard let url = Self.normalizedURL(from: rawInput) else {
            lastError = "请输入有效的 http(s) 地址。"
            return false
        }
        lastError = nil
        let baseString = Self.baseOriginString(from: url)
        serverURLString = baseString
        if !recentURLs.contains(baseString) {
            recentURLs = [baseString] + recentURLs.prefix(5)
        }
        // Keep full URL (including QR fragment `#t=...`) for this initial navigation.
        pendingLoadURL = url
        loadToken = UUID()
        showSetupSheet = false
        return true
    }

    func invoke(_ action: NativeAction) {
        if case .reload = action {
            lastError = nil
        }
        onInvokeAction?(action)
    }

    func updateNativeBarMode(_ mode: String) {
        guard mode != nativeBarMode else { return }
        nativeBarMode = mode
        onSyncBarMode?(mode)
    }

    func applyBridgePayload(_ dict: [String: Any]) {
        var next = bridge
        next.inConversation = (dict["inConversation"] as? Bool) ?? false
        if let t = dict["title"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            next.title = t.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            next.title = "DSH Remote"
        }
        next.hasDrawerOpener = (dict["hasDrawerOpener"] as? Bool) ?? false
        next.hasSidebarToggle = (dict["hasSidebarToggle"] as? Bool) ?? false
        next.drawerOpen = (dict["drawerOpen"] as? Bool) ?? false
        next.hasNewSession = (dict["hasNewSession"] as? Bool) ?? false
        next.modelLabel = (dict["modelLabel"] as? String) ?? ""
        next.permissionLabel = (dict["permissionLabel"] as? String) ?? ""
        next.costText = (dict["costText"] as? String) ?? ""
        next.contextText = (dict["contextText"] as? String) ?? ""
        next.hasModelPicker = (dict["hasModelPicker"] as? Bool) ?? false
        next.hasPermissionPicker = (dict["hasPermissionPicker"] as? Bool) ?? false
        next.hasAttach = (dict["hasAttach"] as? Bool) ?? false
        next.hasRightbar = (dict["hasRightbar"] as? Bool) ?? false
        next.rightbarOpen = (dict["rightbarOpen"] as? Bool) ?? false
        next.hasSplit = (dict["hasSplit"] as? Bool) ?? false
        next.splitOpen = (dict["splitOpen"] as? Bool) ?? false
        next.hasMoreActions = (dict["hasMoreActions"] as? Bool) ?? false
        next.hasMoreViews = (dict["hasMoreViews"] as? Bool) ?? false
        next.isDark = (dict["isDark"] as? Bool) ?? next.isDark
        if let bg = dict["bg"] as? String, !bg.isEmpty {
            next.backgroundHex = bg
        }
        if let rawTabs = dict["tabs"] as? [[String: Any]] {
            next.tabs = rawTabs.enumerated().compactMap { idx, item in
                guard let label = item["title"] as? String, !label.isEmpty else { return nil }
                return BridgeTabItem(
                    index: (item["index"] as? Int) ?? idx,
                    title: label,
                    selected: (item["selected"] as? Bool) ?? false
                )
            }
        }
        if next != bridge {
            bridge = next
        }
    }

    static func normalizedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else {
            return nil
        }
        return url
    }

    static func baseOriginString(from url: URL) -> String {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        comps.path = "/"
        comps.query = nil
        comps.fragment = nil
        return comps.string ?? url.absoluteString
    }
}

extension UIColor {
    convenience init?(cssColor raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            var value: UInt64 = 0
            guard Scanner(string: hex).scanHexInt64(&value) else { return nil }
            if hex.count == 6 {
                self.init(
                    red: CGFloat((value >> 16) & 0xff) / 255,
                    green: CGFloat((value >> 8) & 0xff) / 255,
                    blue: CGFloat(value & 0xff) / 255,
                    alpha: 1
                )
                return
            }
            if hex.count == 3 {
                self.init(
                    red: CGFloat(((value >> 8) & 0xf) * 17) / 255,
                    green: CGFloat(((value >> 4) & 0xf) * 17) / 255,
                    blue: CGFloat((value & 0xf) * 17) / 255,
                    alpha: 1
                )
                return
            }
        }
        if s.hasPrefix("rgb") {
            let nums = s
                .components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted)
                .compactMap { Double($0) }
            if nums.count >= 3 {
                let alpha = nums.count >= 4 ? nums[3] : 1.0
                if alpha < 0.05 { return nil }
                self.init(red: nums[0] / 255, green: nums[1] / 255, blue: nums[2] / 255, alpha: alpha)
                return
            }
        }
        return nil
    }
}
