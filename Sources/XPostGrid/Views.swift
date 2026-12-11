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

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { model.sidebarVisible ? .all : .detailOnly },
                set: { model.sidebarVisible = $0 != .detailOnly })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibility) {
            Sidebar(model: model)
                .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
        } detail: {
            WebView(webView: model.feed)
                .navigationTitle("XPostGrid")
                .navigationSubtitle(model.status)
                .toolbar { toolbar }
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
struct TopicBar: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(model.topics) { topic in
                        TopicButton(topic: topic) { model.selectTopic(topic.id) }
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .frame(minWidth: 120, idealWidth: 720, maxWidth: 860)
        .animation(.smooth(duration: 0.2), value: model.topics)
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

/// The original post, opened from a card, in a sheet over the timeline.
struct PostSheet: View {
    let request: PostRequest
    let onFailure: () -> Void
    let close: () -> Void
    @State private var webView: WKWebView?
    @State private var keyMonitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("X 原帖").font(.headline)
                Spacer()
                Button("关闭", action: close)
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            if let webView {
                WebView(webView: webView)
            } else {
                Spacer()
            }
        }
        .frame(minWidth: 560, idealWidth: 920, minHeight: 480, idealHeight: 820)
        .onAppear {
            webView = PostWebView.make(url: request.url, onFailure: onFailure)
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
}

@MainActor
enum PostWebView {
    private static var delegates: [ObjectIdentifier: PostNavigationDelegate] = [:]

    static func make(url: URL, onFailure: @escaping () -> Void) -> WKWebView {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: styleScript(resourceText("embedded-content", "css"), id: "x-reader-embedded"),
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: readerWorld))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController = controller
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = safariUserAgent
        let delegate = PostNavigationDelegate(onFailure: onFailure)
        delegates = delegates.filter { $0.value.webView != nil }
        delegate.webView = webView
        delegates[ObjectIdentifier(webView)] = delegate
        webView.navigationDelegate = delegate
        webView.load(URLRequest(url: url))
        return webView
    }
}

@MainActor
final class PostNavigationDelegate: NSObject, WKNavigationDelegate {
    weak var webView: WKWebView?
    let onFailure: () -> Void

    init(onFailure: @escaping () -> Void) {
        self.onFailure = onFailure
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
