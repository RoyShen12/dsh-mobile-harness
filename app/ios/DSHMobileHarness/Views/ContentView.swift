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
/// iPhone Duo 84pt side bar (outer portrait & inner landscape) and returns them to the top row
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
        // Leading: sidebar drawer toggle (shown when the page is in drawer mode)
        if store.bridge.hasDrawerOpener {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    store.invoke(.toggleSidebar)
                } label: {
                    Image(systemName: store.bridge.drawerOpen ? "sidebar.leading" : "sidebar.left")
                }
                .accessibilityLabel("侧边栏")
            }
        }

        // View tabs: Chat / Trace / Cost (pure SF Symbols -> native 48pt vertical Liquid Glass pills on Duo)
        if store.bridge.inConversation && !store.bridge.tabs.isEmpty {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if isVerticalBar {
                    ForEach(store.bridge.tabs.prefix(3)) { tab in
                        Button {
                            store.invoke(.selectTab(tab.index))
                        } label: {
                            Image(systemName: tab.symbolName)
                                .foregroundStyle(tab.selected ? Color.accentColor : Color.primary)
                        }
                        .accessibilityLabel(tab.title)
                    }
                } else {
                    Menu {
                        ForEach(store.bridge.tabs) { tab in
                            Button {
                                store.invoke(.selectTab(tab.index))
                            } label: {
                                Label(tab.title, systemImage: tab.selected ? "checkmark" : tab.symbolName)
                            }
                        }
                        if store.bridge.hasMoreViews {
                            Divider()
                            Button {
                                store.invoke(.openMoreViews)
                            } label: {
                                Label("更多视图", systemImage: "square.grid.2x2")
                            }
                        }
                    } label: {
                        Image(systemName: activeTabSymbol)
                    }
                    .accessibilityLabel("切换视图")
                }
            }
        }

        // Secondary session tools: rightbar, split, more menu.
        // In vertical bar mode (outer portrait & inner landscape), `.bottomBar` seats them neatly at
        // the thumb-friendly lower half of the 84pt side strip.
        // In horizontal mode (inner portrait), keep them in `.topBarTrailing` so no bottom bar steals
        // vertical height from the composer.
        ToolbarItemGroup(placement: isVerticalBar ? .bottomBar : .topBarTrailing) {
            if store.bridge.hasRightbar {
                Button {
                    store.invoke(.toggleRightbar)
                } label: {
                    Image(systemName: store.bridge.rightbarOpen ? "sidebar.trailing" : "sidebar.right")
                        .foregroundStyle(store.bridge.rightbarOpen ? Color.accentColor : Color.primary)
                }
                .accessibilityLabel("右侧边栏")
            }

            if store.bridge.hasSplit {
                Button {
                    store.invoke(.toggleSplit)
                } label: {
                    Image(systemName: "rectangle.split.2x1")
                }
                .accessibilityLabel("分屏")
            }

            Menu {
                if store.bridge.hasMoreActions {
                    Button {
                        store.invoke(.openMoreActions)
                    } label: {
                        Label("会话更多操作", systemImage: "ellipsis.bubble")
                    }
                }
                if store.bridge.hasMoreViews {
                    Button {
                        store.invoke(.openMoreViews)
                    } label: {
                        Label("更多视图", systemImage: "square.grid.2x2")
                    }
                }
                if store.bridge.hasMoreActions || store.bridge.hasMoreViews {
                    Divider()
                }
                Button {
                    store.invoke(.reload)
                } label: {
                    Label("刷新页面", systemImage: "arrow.clockwise")
                }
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
