import AppKit
import SwiftUI
import WebKit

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
        // The page stays hidden while X boots (a white page, its logo, a spinner, an empty composer that becomes the
        // reply a moment later) and fades in once what was asked for is on it; the sheet shows our spinner meanwhile.
        WebView(webView: page.webView)
            .opacity(page.ready ? 1 : 0)
            .overlay {
                if !page.ready {
                    LoadingSpinner()
                        .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.2), value: page.ready)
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
                .help(page.canGoBack ? L("返回", "Back") : L("关闭", "Close"))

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
                .help(L("在浏览器中打开", "Open in Browser"))

                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
                .help(L("关闭（Esc）", "Close (Esc)"))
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
    @Published private(set) var title = L("帖子", "Post")
    /// Whether the page shows what was asked for yet (see `readyScript`).
    @Published private(set) var ready = false
    let webView: WKWebView
    private var onFailure: () -> Void = {}
    private var observations: [NSKeyValueObservation] = []

    /// X's own top bar ("← 帖子", over an article "← 预览") is hidden because the sheet header replaces it.
    private static let css = resourceText("embedded-content", "css") + """

    [data-testid="primaryColumn"] div[aria-label] > div:first-child:has([data-testid="app-bar-back"]):not(:has(article)),
    :has([data-testid="twitterArticleReadView"])
        > div:has([data-testid="app-bar-back"]):not(:has([data-testid="twitterArticleReadView"])) {
        display: none !important;
    }
    """

    /// Says when the page is worth showing: the post (on the reply page X's composer, for an article its text) is there and the page has
    /// stopped changing for a moment, as X first renders an empty composer and fills in the post replied to after.
    /// It gives up waiting after eight seconds and lets the page show as it is.
    private static let readyScript = """
    (() => {
        if (!['x.com', 'www.x.com'].includes(location.hostname)) return;
        const started = Date.now();
        let last = '', since = 0;
        const check = () => {
            const article = location.pathname.startsWith('/compose/articles/');
            const reply = !article && (location.pathname.startsWith('/intent/') || location.pathname.startsWith('/compose/'));
            const key = document.querySelector(article ? '[data-testid="twitterArticleReadView"]'
                : reply ? '[data-testid="tweetTextarea_0"]' : 'article[data-testid="tweet"]');
            const shape = key ? [document.documentElement.scrollHeight, Math.round(key.getBoundingClientRect().top),
                document.querySelectorAll('img').length].join() : '';
            if (shape !== last) { last = shape; since = Date.now(); }
            if ((key && Date.now() - since >= 300) || Date.now() - started > 8000) {
                window.webkit.messageHandlers.postReady.postMessage(true);
                return;
            }
            setTimeout(check, 50);
        };
        check();
    })();
    """

    override init() {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: styleScript(Self.css, id: "x-reader-embedded"),
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: readerWorld))
        controller.addUserScript(WKUserScript(source: Self.readyScript, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: readerWorld))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController = controller
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = safariUserAgent
        super.init()
        webView.navigationDelegate = self
        // No white page before X paints its own background.
        webView.underPageBackgroundColor = .clear
        webView.setValue(false, forKey: "drawsBackground")
        controller.add(ReadyHandler { [weak self] in self?.ready = true }, contentWorld: readerWorld, name: "postReady")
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
        if parts.count >= 3, parts[1] == "status" { return parts.count > 3 ? L("帖子详情", "Post Details") : L("帖子", "Post") }
        if parts.count == 1, !["home", "explore", "notifications", "messages", "search"].contains(parts[0]) {
            return "@" + parts[0]
        }
        if parts.first == "search" { return L("搜索", "Search") }
        if parts.count >= 2, parts[0] == "compose", parts[1] == "articles" { return L("文章", "Article") }
        if parts.first == "intent" || parts.first == "compose" { return L("回复", "Reply") }
        return "X"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        ready = true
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

/// Passes the page's "ready" message on without the content controller keeping the page alive.
private final class ReadyHandler: NSObject, WKScriptMessageHandler {
    let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { action() }
    }
}
