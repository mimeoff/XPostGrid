import AppKit
import SwiftUI
import Translation
import WebKit

struct WebView: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

struct ContentView: View {
    @ObservedObject var model: ReaderModel
    @Binding var theme: Theme
    @State private var detailWidth: CGFloat = 1200

    /// The topic bar gets what the detail column has left after the title and the trailing buttons.
    private var topicBarWidth: CGFloat {
        // With the sidebar hidden its toggle moves into this toolbar too.
        min(max(detailWidth - (model.sidebarVisible ? 550 : 630), 240), 1400)
    }

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { model.sidebarVisible ? .all : .detailOnly },
                set: { model.sidebarVisible = $0 != .detailOnly })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibility) {
            Sidebar(model: model)
                .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
        } detail: {
            ZStack {
                // While X's composer or a menu is open the (then transparent) page goes over the native cards.
                WebView(webView: model.webView)
                    .zIndex(model.feed.overlay ? 1 : 0)
                if model.nativeCards && model.cardsEnabled && (model.feed.visible || model.startingUp) {
                    NativeFeedView(model: model)
                        .transition(.opacity)
                        .zIndex(model.feed.overlay ? 0 : 1)
                }
            }
            .coordinateSpace(.named("detail"))
            .animation(.smooth(duration: 0.2), value: model.nativeCards && (model.feed.visible || model.startingUp))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailWidth = $0 }
                .navigationTitle("XPostGrid")
                .navigationSubtitle(model.status)
                .toolbar { toolbar }
                // Only the native cards scroll in the app, so the web views always keep the toolbar.
                .toolbarVisibility(model.toolbarHidden && model.nativeCards && model.cardsEnabled ? .hidden : .visible,
                                   for: .windowToolbar)
        }
        .sheet(item: $model.post) { request in
            PostSheet(request: request, onFailure: model.postFailed) { model.post = nil }
        }
        // Offers the system download of a translation language pack the first time one is needed.
        .translationTask(model.translationDownload) { [model] session in
            let installed: Bool
            do {
                try await session.prepareTranslation()
                installed = true
            } catch {
                installed = false
            }
            await model.translationDownloadFinished(installed: installed)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if !model.topics.isEmpty {
            // The topic buttons carry their own glass, so the toolbar's shared capsule is left off.
            ToolbarItem(placement: .principal) {
                TopicBar(model: model)
                    .frame(width: topicBarWidth)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button(action: model.signIn) {
                Label("登录 X", systemImage: "person.crop.circle.badge.plus")
            }
            .help("登录 X")
            Button(action: model.reload) {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .help("刷新（⌘R）")
            Button {
                model.nativeCards.toggle()
            } label: {
                Label(model.nativeCards ? "网页卡片" : "原生卡片",
                      systemImage: model.nativeCards ? "globe" : "square.stack")
            }
            .help(model.nativeCards ? "改用网页绘制的卡片" : "改用原生液态玻璃卡片")
            Button(action: model.toggleLayout) {
                Label(model.cardsEnabled ? "原网页" : "卡片",
                      systemImage: model.cardsEnabled ? "doc.richtext" : "square.grid.2x2")
            }
            .help(model.cardsEnabled ? "显示 X 原网页" : "显示卡片")
        }
        ToolbarItem(placement: .primaryAction) {
            Picker("外观", selection: $theme) {
                Image(systemName: "sun.max").help("亮色模式").tag(Theme.light)
                Image(systemName: "moon").help("暗色模式").tag(Theme.dark)
                Image(systemName: "circle.lefthalf.filled").help("自动（跟随系统）").tag(Theme.system)
            }
            .pickerStyle(.segmented)
            .help("界面外观")
        }
    }
}
