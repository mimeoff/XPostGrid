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

struct Sidebar: View {
    @ObservedObject var model: ReaderModel

    private var selection: Binding<Destination?> {
        Binding(get: { model.active }, set: { if let destination = $0 { model.go(destination) } })
    }

    var body: some View {
        List(selection: selection) {
            Section {
                ForEach(Destination.allCases) { destination in
                    Label(destination.title, systemImage: destination.symbol)
                        .tag(destination)
                }
            }
            if !model.moreItems.isEmpty {
                Section("更多") {
                    ForEach(model.moreItems, id: \.self) { label in
                        Button { model.selectMore(label) } label: {
                            Label(label, systemImage: moreSymbol(label))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help(label)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: model.compose) {
                Label("发帖", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(12)
        }
    }

    private func moreSymbol(_ label: String) -> String {
        let matches: [(String, String)] = [
            ("设置|設置|設定|隐私|隱私|settings|privacy", "gearshape"),
            ("认证|認證|订阅|訂閱|premium|verified|subscriptions", "checkmark.seal"),
            ("变现|變現|收益|moneti[sz]|earnings", "dollarsign.circle"),
            ("分析|创作者|創作者|analytics|creator", "chart.bar"),
            ("显示|顯示|外观|外觀|display|appearance", "display"),
            ("帮助|幫助|支援|help|support", "questionmark.circle")
        ]
        return matches.first { label.range(of: $0.0, options: [.regularExpression, .caseInsensitive]) != nil }?.1
            ?? "ellipsis.circle"
    }
}

/// X's timeline tabs (or the creator studio tools), as Liquid Glass buttons in the toolbar.
/// X's topic tabs as glass buttons. When they do not all fit, the row scrolls (trackpad or the arrow buttons), its
/// cut-off edges fade out, the selected topic is kept in view, and a menu lists every topic.
struct TopicBar: View {
    @ObservedObject var model: ReaderModel
    @State private var scrollPosition = ScrollPosition(edge: .leading)
    @State private var canScrollBack = false
    @State private var canScrollForward = false
    @State private var offset: CGFloat = 0
    @State private var viewport: CGFloat = 0

    var body: some View {
        HStack(spacing: 6) {
            if canScrollBack || canScrollForward {
                arrow("chevron.left", enabled: canScrollBack) { scroll(by: -1) }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 4) {
                    HStack(spacing: 4) {
                        ForEach(model.topics) { topic in
                            TopicButton(topic: topic) { model.selectTopic(topic.id) }
                                .id(topic.id)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                }
                // When every topic fits, the row sits in the middle of the bar instead of at its leading edge.
                .frame(minWidth: viewport, alignment: .center)
            }
            .scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                [geometry.contentOffset.x, geometry.containerSize.width, geometry.contentSize.width]
            } action: { _, value in
                offset = value[0]
                viewport = value[1]
                canScrollBack = value[0] > 1
                canScrollForward = value[0] + value[1] < value[2] - 1
            }
            .mask(edgeFade)
            .onChange(of: model.topics.first(where: \.selected)?.id, initial: true) { _, id in
                guard let id else { return }
                withAnimation(.smooth) { scrollPosition.scrollTo(id: id, anchor: .center) }
            }
            if canScrollBack || canScrollForward {
                arrow("chevron.right", enabled: canScrollForward) { scroll(by: 1) }
                Menu {
                    ForEach(model.topics) { topic in
                        Toggle(topic.label, isOn: Binding(get: { topic.selected },
                                                          set: { _ in model.selectTopic(topic.id) }))
                    }
                } label: {
                    Image(systemName: "list.bullet")
                }
                .menuIndicator(.hidden)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .fixedSize()
                .help("全部专题")
            }
        }
        .animation(.smooth(duration: 0.2), value: model.topics)
        .animation(.smooth(duration: 0.2), value: canScrollBack || canScrollForward)
    }

    private func arrow(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .disabled(!enabled)
        .help(symbol == "chevron.left" ? "向左滚动专题" : "向右滚动专题")
    }

    /// Scrolls the row by most of its visible width.
    private func scroll(by direction: CGFloat) {
        withAnimation(.smooth) { scrollPosition.scrollTo(x: max(0, offset + direction * viewport * 0.8)) }
    }

    /// Fades only the edges that hide more topics.
    private var edgeFade: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: canScrollBack ? 24 : 0)
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: canScrollForward ? 24 : 0)
        }
    }
}

struct TopicButton: View {
    let topic: Topic
    let action: () -> Void

    var body: some View {
        if topic.selected {
            Button(topic.label, action: action)
                .buttonStyle(.glassProminent)
                .help(topic.description ?? topic.label)
        } else {
            Button(topic.label, action: action)
                .buttonStyle(.glass)
                .help(topic.description ?? topic.label)
        }
    }
}

/// The original post, opened from a card, in a sheet over the timeline. One Liquid Glass header replaces both the
/// old title row and X's own "← 帖子" bar: back (or close when there is nothing to go back to), the page title,
/// open in browser, and close.
struct PostSheet: View {
    let request: PostRequest
    let onFailure: () -> Void
    let close: () -> Void
    @StateObject private var page = PostPage()
    @State private var keyMonitor: Any?

    var body: some View {
        WebView(webView: page.webView)
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .frame(minWidth: 680, idealWidth: 680, minHeight: 480, idealHeight: 820)
            .onAppear {
                page.load(request.url, onFailure: onFailure)
                // Escape closes the sheet even while the web page has keyboard focus.
                keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    if event.keyCode == 53 {
                        close()
                        return nil
                    }
                    return event
                }
            }
            .onDisappear {
                if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
                keyMonitor = nil
            }
    }

    private var header: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    if page.canGoBack { page.webView.goBack() } else { close() }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .help(page.canGoBack ? "返回" : "关闭")

                Text(page.title)
                    .font(.headline)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(.smooth(duration: 0.2), value: page.title)

                Spacer(minLength: 8)

                Button {
                    if let url = page.webView.url { NSWorkspace.shared.open(url) }
                } label: {
                    Image(systemName: "safari")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .help("在浏览器中打开")

                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
                .help("关闭（Esc）")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}

/// The web view in the post sheet, with what the header needs to know about it.
@MainActor
final class PostPage: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var canGoBack = false
    @Published private(set) var title = "帖子"
    let webView: WKWebView
    private var onFailure: () -> Void = {}
    private var observations: [NSKeyValueObservation] = []

    /// X's own top bar ("← 帖子") is hidden because the sheet header replaces it.
    private static let css = resourceText("embedded-content", "css") + """

    [data-testid="primaryColumn"] div[aria-label] > div:first-child:has([data-testid="app-bar-back"]):not(:has(article)) {
        display: none !important;
    }
    """

    override init() {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: styleScript(Self.css, id: "x-reader-embedded"),
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: readerWorld))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController = controller
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = safariUserAgent
        super.init()
        webView.navigationDelegate = self
        observations = [
            webView.observe(\.canGoBack) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.canGoBack = webView.canGoBack }
            },
            webView.observe(\.url) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.title = Self.title(for: webView.url) }
            }
        ]
    }

    func load(_ url: URL, onFailure: @escaping () -> Void) {
        self.onFailure = onFailure
        guard webView.url == nil else { return }
        webView.load(URLRequest(url: url))
    }

    /// A short title from the URL: a post, a profile (@name), or X.
    private static func title(for url: URL?) -> String {
        let parts = url?.pathComponents.filter { $0 != "/" } ?? []
        if parts.count >= 3, parts[1] == "status" { return parts.count > 3 ? "帖子详情" : "帖子" }
        if parts.count == 1, !["home", "explore", "notifications", "messages", "search"].contains(parts[0]) {
            return "@" + parts[0]
        }
        if parts.first == "search" { return "搜索" }
        return "X"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        onFailure()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // Links away from X open in the default browser.
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url,
           !isXURL(url), ["http", "https"].contains(url.scheme) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
}
