import SwiftUI
import WebKit

struct Post: Decodable, Identifiable {
    let id: String
    let author: String
    let text: String
    let timestamp: String?
    let url: URL
}

@MainActor
final class Reader: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var posts: [Post] = []
    @Published var selection: String?
    @Published private(set) var showingFeed = true
    @Published private(set) var status = "正在打开 X…"

    let feed = WKWebView()
    let detail = WKWebView()
    private var popupWindows: [ObjectIdentifier: NSWindow] = [:]
    private var scanning = false
    private var pageKey: String?

    override init() {
        super.init()
        feed.navigationDelegate = self
        feed.uiDelegate = self
        detail.uiDelegate = self
        feed.load(URLRequest(url: URL(string: "https://x.com/home")!))
    }

    func showFeed() {
        selection = nil
        showingFeed = true
    }

    func signIn() {
        showFeed()
        feed.load(URLRequest(url: URL(string: "https://x.com/i/flow/login")!))
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popup.uiDelegate = self
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 620),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "X 网页窗口"
        window.contentView = popup
        popupWindows = popupWindows.filter { $0.value.isVisible }
        popupWindows[ObjectIdentifier(popup)] = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        popupWindows.removeValue(forKey: ObjectIdentifier(webView))?.close()
    }

    func reload() {
        if showingFeed {
            posts = []
            feed.reload()
        } else {
            detail.reload()
        }
    }

    func open(_ id: String?) {
        guard let id, let post = posts.first(where: { $0.id == id }) else { return }
        showingFeed = false
        detail.load(URLRequest(url: post.url))
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        status = "正在打开 X…"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled {
            status = "X 加载失败：\(error.localizedDescription)"
        }
    }

    func scan() async {
        guard showingFeed, !scanning, !feed.isLoading,
              let host = feed.url?.host, ["x.com", "www.x.com"].contains(host) else { return }
        scanning = true
        defer { scanning = false }

        do {
            guard let json = try await feed.evaluateJavaScript(Self.readTimeline, in: nil, contentWorld: .defaultClient) as? String else { return }
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
            if snapshot.page != pageKey {
                pageKey = snapshot.page
                posts = []
            }
            guard !snapshot.posts.isEmpty else {
                status = posts.isEmpty ? "请在右侧登录 X 或打开时间线" : "\(posts.count) 条帖子"
                return
            }

            // X can remove earlier rows as you scroll. Keep posts already read on this timeline.
            var seen = Set(posts.map(\.id))
            posts.append(contentsOf: snapshot.posts.filter { seen.insert($0.id).inserted })
            status = "\(posts.count) 条帖子 · 在右侧滚动可加载更多"
        } catch {
            status = "暂时无法读取时间线"
        }
    }

    private struct Snapshot: Decodable {
        let page: String
        let posts: [Post]
    }

    private static let readTimeline = """
    (() => {
        const tabs = document.querySelectorAll('main [role="tab"][aria-selected="true"]');
        const page = location.pathname + location.search + Array.from(tabs, tab => tab.innerText).join('|');
        const posts = [];
        for (const article of document.querySelectorAll('main article[data-testid="tweet"]')) {
            const authorBlock = article.querySelector('[data-testid="User-Name"]');
            const time = authorBlock?.querySelector('time');
            const link = time?.closest('a[href]');
            if (!link) continue;

            const url = new URL(link.getAttribute('href'), location.origin);
            const match = url.pathname.match(/^\\/[^/]+\\/status\\/(\\d+)\\/?$/);
            if (url.origin !== location.origin || !match) continue;
            url.search = '';
            url.hash = '';

            const author = authorBlock.innerText.split('\\n').map(line => line.trim()).find(Boolean);
            const body = Array.from(article.querySelectorAll('[data-testid="tweetText"]'))
                .find(node => !node.closest('[data-testid="quoteTweet"], [role="link"]'));
            posts.push({
                id: match[1],
                author: author || url.pathname.split('/')[1],
                text: body?.innerText.trim() || '打开原帖查看完整内容',
                timestamp: time.getAttribute('datetime'),
                url: url.href
            });
        }
        return JSON.stringify({ page, posts });
    })()
    """
}

struct WebPanel: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

struct ReaderView: View {
    @StateObject private var reader = Reader()

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                Text("时间线")
                    .font(.title2.bold())
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                Text(reader.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                if reader.posts.isEmpty {
                    Spacer()
                    Text("打开 X 时间线后，帖子会显示在这里。")
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                    Spacer()
                } else {
                    List(reader.posts, selection: $reader.selection) { post in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(post.author).font(.headline)
                            if let timestamp = post.timestamp,
                               let date = try? Date(timestamp, strategy: .iso8601) {
                                Text(date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(post.text)
                                .lineLimit(4)
                                .font(.subheadline)
                        }
                        .padding(.vertical, 6)
                        .tag(post.id)
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minWidth: 265, idealWidth: 330, maxWidth: 520)

            VStack(spacing: 0) {
                HStack {
                    Text(reader.showingFeed ? "X 时间线" : "X 原帖").font(.headline)
                    Spacer()
                    if reader.showingFeed && reader.posts.isEmpty {
                        Button("打开 X 登录页", action: reader.signIn)
                    }
                    Button("刷新", action: reader.reload)
                    Button("返回时间线", action: reader.showFeed)
                        .disabled(reader.showingFeed)
                }
                .padding(12)
                Divider()
                ZStack {
                    WebPanel(webView: reader.feed)
                        .opacity(reader.showingFeed ? 1 : 0)
                        .allowsHitTesting(reader.showingFeed)
                        .accessibilityHidden(!reader.showingFeed)
                    if !reader.showingFeed {
                        WebPanel(webView: reader.detail)
                    }
                }
            }
            .frame(minWidth: 480)
        }
        .frame(minWidth: 760, minHeight: 460)
        .onChange(of: reader.selection) { _, selection in reader.open(selection) }
        .task {
            while !Task.isCancelled {
                await reader.scan()
                try? await Task.sleep(for: .milliseconds(900))
            }
        }
    }
}

@main
struct XReaderApp: App {
    var body: some Scene {
        WindowGroup("X 阅读器") {
            ReaderView()
        }
        .defaultSize(width: 1100, height: 720)
    }
}
