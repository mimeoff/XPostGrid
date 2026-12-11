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
        if parts.count >= 3, parts[1] == "status" { return parts.count > 3 ? L("帖子详情", "Post Details") : L("帖子", "Post") }
        if parts.count == 1, !["home", "explore", "notifications", "messages", "search"].contains(parts[0]) {
            return "@" + parts[0]
        }
        if parts.first == "search" { return L("搜索", "Search") }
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
