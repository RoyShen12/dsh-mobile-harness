import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: ConnectionStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            DuoHostedSurface()
        }
        .preferredColorScheme(store.bridge.isDark ? .dark : .light)
        .sheet(isPresented: $store.showSetupSheet) {
            ConnectionSetupSheet()
                .environmentObject(store)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.onSyncBarMode?(store.nativeBarMode)
            }
        }
    }
}

/// Hosted inside NavigationStack so iOS 27.1+ automatically promotes all toolbar items into the
/// iPhone Duo 84pt side bar (outer portrait, outer landscape, and inner landscape) and returns them to the top row
/// alongside the corner status cluster in inner portrait.
private struct DuoHostedSurface: View {
    @EnvironmentObject private var store: ConnectionStore

    var body: some View {
        if #available(iOS 27.1, *) {
            Duo27Surface()
        } else {
            LegacySurface()
        }
    }
}

@available(iOS 27.1, *)
private struct Duo27Surface: View {
    @EnvironmentObject private var store: ConnectionStore
    @Environment(\.toolbarVerticalEdge) private var verticalEdge

    private var isVerticalBar: Bool { verticalEdge != nil }

    var body: some View {
        baseSurface
            .navigationTitle(isVerticalBar ? "" : store.bridge.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVerticalBehavior(.automatic)
            .toolbarVerticalCompressionBehavior(.prefersToolbarItems)
            .toolbar {
                duoToolbarContent
            }
            .onAppear {
                store.updateNativeBarMode(isVerticalBar ? "vertical" : "horizontal")
            }
            .onChange(of: verticalEdge) { _, edge in
                store.updateNativeBarMode(edge != nil ? "vertical" : "horizontal")
            }
    }

    private var baseSurface: some View {
        ZStack {
            Color(uiColor: store.bridge.backgroundColor)
                .ignoresSafeArea()

            if store.pendingLoadURL != nil {
                DSHWebView(
                    store: store,
                    url: store.pendingLoadURL,
                    loadToken: store.loadToken,
                    nativeBarMode: isVerticalBar ? "vertical" : "horizontal"
                )
                .ignoresSafeArea(.container, edges: .all)
            } else {
                emptyPlaceholder
            }

            if let error = store.lastError {
                errorBanner(error)
            }
        }
    }

    @ToolbarContentBuilder
    private var duoToolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            if store.bridge.hasSidebarToggle {
                Button {
                    store.invoke(.toggleSidebar)
                } label: {
                    Image(systemName: store.bridge.drawerOpen ? "sidebar.leading" : "sidebar.left")
                }
                .accessibilityLabel("侧边栏")
            }
            if store.bridge.hasNewSession {
                Button {
                    store.invoke(.newSession)
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel("新建会话")
            }
        }

        if isVerticalBar {
            if store.bridge.inConversation && !store.bridge.tabs.isEmpty {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ForEach(store.bridge.tabs.prefix(3)) { tab in
                        Button {
                            store.invoke(.selectTab(tab.index))
                        } label: {
                            Image(systemName: tab.symbolName)
                                .foregroundStyle(tab.selected ? Color.accentColor : Color.primary)
                        }
                        .accessibilityLabel(tab.title)
                    }
                }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                secondaryTools
            }
        } else {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if store.bridge.inConversation && !store.bridge.tabs.isEmpty {
                    viewMenu
                }
                secondaryTools
            }
        }
    }

    private var viewMenu: some View {
        Menu {
            ForEach(store.bridge.tabs) { tab in
                Button {
                    store.invoke(.selectTab(tab.index))
                } label: {
                    Label(tab.title, systemImage: tab.selected ? "checkmark" : tab.symbolName)
                }
            }
        } label: {
            Image(systemName: activeTabSymbol)
        }
        .accessibilityLabel("切换视图")
    }

    @ViewBuilder
    private var secondaryTools: some View {
        let bridge = store.bridge
        if bridge.inConversation && (bridge.hasModelPicker || bridge.hasPermissionPicker || bridge.hasAttach
            || !bridge.modelLabel.isEmpty || !bridge.permissionLabel.isEmpty || !usageStatus.isEmpty) {
            controlsMenu
        }
        if bridge.hasRightbar {
            Button {
                store.invoke(.toggleRightbar)
            } label: {
                Image(systemName: bridge.rightbarOpen ? "sidebar.trailing" : "sidebar.right")
                    .foregroundStyle(bridge.rightbarOpen ? Color.accentColor : Color.primary)
            }
            .accessibilityLabel("右侧边栏")
        }
        moreMenu
    }

    private var usageStatus: String {
        let bridge = store.bridge
        return [bridge.costText.isEmpty ? nil : "费用 \(bridge.costText)",
                bridge.contextText.isEmpty ? nil : "上下文 \(bridge.contextText)"]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private var controlsMenu: some View {
        let bridge = store.bridge
        return Menu {
            if !bridge.modelLabel.isEmpty {
                Button("模型：\(bridge.modelLabel)") {}.disabled(true)
            }
            if !bridge.permissionLabel.isEmpty {
                Button("权限：\(bridge.permissionLabel)") {}.disabled(true)
            }
            if !usageStatus.isEmpty {
                Button(usageStatus) {}.disabled(true)
            }
            if !bridge.modelLabel.isEmpty || !bridge.permissionLabel.isEmpty || !usageStatus.isEmpty {
                Divider()
            }
            if bridge.hasModelPicker {
                actionButton("切换模型", symbol: "cpu", action: .openModelPicker)
            }
            if bridge.hasPermissionPicker {
                actionButton("切换权限", symbol: "lock.shield", action: .openPermissionPicker)
            }
            if bridge.hasAttach {
                actionButton("添加附件", symbol: "paperclip", action: .openAttach)
            }
            if !usageStatus.isEmpty {
                actionButton("费用与上下文详情", symbol: "chart.bar", action: .openCostDetail)
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .accessibilityLabel("会话控制")
    }

    private var moreMenu: some View {
        Menu {
            if store.bridge.hasSplit {
                actionButton(store.bridge.splitOpen ? "退出分屏" : "分屏", symbol: "rectangle.split.2x1", action: .toggleSplit)
            }
            if store.bridge.hasMoreActions {
                actionButton("会话更多操作", symbol: "ellipsis.bubble", action: .openMoreActions)
            }
            if store.bridge.hasMoreViews {
                actionButton("更多视图", symbol: "square.grid.2x2", action: .openMoreViews)
            }
            if store.bridge.hasSplit || store.bridge.hasMoreActions || store.bridge.hasMoreViews {
                Divider()
            }
            Menu {
                actionButton("插件", symbol: "puzzlepiece", action: .openNavItem("插件"))
                actionButton("自动化任务", symbol: "clock", action: .openNavItem("自动化任务"))
                actionButton("远程", symbol: "iphone", action: .openNavItem("远程"))
                actionButton("搜索", symbol: "magnifyingglass", action: .openNavItem("搜索"))
            } label: {
                Label("快捷导航", systemImage: "arrow.turn.up.right")
            }
            Divider()
            actionButton("刷新页面", symbol: "arrow.clockwise", action: .reload)
            Button {
                store.showSetupSheet = true
            } label: {
                Label("连接设置 / 扫码", systemImage: "qrcode.viewfinder")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("更多")
    }

    private func actionButton(_ title: String, symbol: String, action: NativeAction) -> some View {
        Button {
            store.invoke(action)
        } label: {
            Label(title, systemImage: symbol)
        }
    }

    private var activeTabSymbol: String {
        store.bridge.tabs.first(where: { $0.selected })?.symbolName ?? "bubble.left.and.bubble.right"
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 16) {
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("尚未配置 DSH 远程入口")
                .font(.headline)
            Button("配置连接 / 扫码") {
                store.showSetupSheet = true
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }

    private func errorBanner(_ message: String) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.footnote)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button("重试") { store.invoke(.reload) }
                    .font(.footnote.weight(.semibold))
                Button("设置") { store.showSetupSheet = true }
                    .font(.footnote)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
    }
}

private struct LegacySurface: View {
    @EnvironmentObject private var store: ConnectionStore

    var body: some View {
        ZStack {
            Color(uiColor: store.bridge.backgroundColor)
                .ignoresSafeArea()
            if store.pendingLoadURL != nil {
                DSHWebView(
                    store: store,
                    url: store.pendingLoadURL,
                    loadToken: store.loadToken,
                    nativeBarMode: "horizontal"
                )
                .ignoresSafeArea(.container, edges: .all)
            }
        }
        .navigationTitle(store.bridge.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.bridge.hasDrawerOpener {
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.invoke(.toggleSidebar) } label: { Image(systemName: "sidebar.left") }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { store.showSetupSheet = true } label: { Image(systemName: "gearshape") }
            }
        }
    }
}
