import AppKit
import SwiftUI
import WebKit

/// The original post, opened from a card, in a sheet over the timeline. One Liquid Glass header replaces both the
/// old title row and X's own "← 帖子" bar: back (or close when there is nothing to go back to), the page title,
/// open in browser, and close.
struct PostSheet: View {
    let request: PostRequest
    @ObservedObject var page: PostPage
    /// The most the sheet may take: the window's height, less a margin.
    let maxHeight: CGFloat
    let onFailure: () -> Void
    let close: () -> Void
    @State private var keyMonitor: Any?
    @State private var headerHeight: CGFloat = 58

    /// A reply's sheet is as tall as X's composer (the post replied to, the text, the tool bar), and grows with
    /// what is written in it; a post's is tall, as long as the window allows.
    private var height: CGFloat {
        // What the reply page says before it shows this reply is about the composer it rested on.
        let content = page.ready ? page.contentHeight : nil
        let wanted = request.reply ? headerHeight + (content ?? 380) : 820
        return max(260, min(wanted, maxHeight))
    }

    var body: some View {
        // The page stays hidden while X boots (a white page, its logo, a spinner, an empty composer that becomes the
        // reply a moment later) and fades in once what was asked for is on it; the sheet shows our spinner meanwhile.
        WebView(webView: page.webView)
            // X's Drafts and Reply at the right end of X's tool bar's row (see `composerScript`).
            .overlay(alignment: .topTrailing) {
                if request.reply, page.ready, let composer = page.composer, let row = composer.row {
                    replyButtons(composer)
                        .frame(height: row.height)
                        .padding(.top, row.top)
                        .padding(.trailing, row.trailing)
                }
            }
            .opacity(page.ready ? 1 : 0)
            .overlay {
                if page.failed {
                    VStack(spacing: 12) {
                        Text(L("X 的回复框没有加载出来", "X's reply box did not load"))
                            .foregroundStyle(.secondary)
                        Button(L("重试", "Try Again")) { page.retry() }
                            .buttonStyle(.glass)
                            .controlSize(.large)
                    }
                    .transition(.opacity)
                } else if !page.ready {
                    LoadingSpinner()
                        .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.2), value: page.ready)
            .safeAreaInset(edge: .top, spacing: 0) {
                header.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            }
            .frame(width: 680, height: height)
            .animation(.smooth(duration: 0.2), value: height)
            .presentationBackground {
                if request.reply { Color.clear.glassEffect(.regular, in: .rect) } else { Color(nsColor: .windowBackgroundColor) }
            }
            .onAppear {
                if request.reply { page.openReply(request.url, onFailure: onFailure) } else { page.load(request.url, onFailure: onFailure) }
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
                // The reply page is kept for the next reply, without what this one left in it.
                if request.reply { page.reset() }
            }
    }

    /// The reply page keeps the replies before this one in its history: there, back closes.
    private var canGoBack: Bool { page.canGoBack && !request.reply }

    private var header: some View {
        GlassEffectContainer(spacing: 8) {
            if request.reply { replyHeader } else { postHeader }
        }
    }

    /// For X's composer, in place of its own top bar (hidden, see `composerScript`): close and the title; X's
    /// Drafts and Reply buttons are on its tool bar's row (see `replyButtons`).
    private var replyHeader: some View {
        HStack(spacing: 10) {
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

            Text(page.title)
                .font(.headline)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// X's Drafts and Reply buttons, which click X's own.
    private func replyButtons(_ composer: PostPage.ComposerBar) -> some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                if let drafts = composer.drafts {
                    Button(drafts) { page.composerAction(.drafts) }
                        .buttonStyle(.glass)
                        .help(L("X 中未发送的帖子", "Unsent posts on X"))
                }
                Button { page.composerAction(.send) } label: {
                    Text(composer.send)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.glassProminent)
                .disabled(!composer.canSend)
                .help(composer.send + L("（⌘↩）", " (⌘↩)"))
            }
            .controlSize(.large)
        }
        .animation(.smooth(duration: 0.2), value: composer.canSend)
    }

    private var postHeader: some View {
            HStack(spacing: 10) {
                Button {
                    if canGoBack { page.webView.goBack() } else { close() }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .help(canGoBack ? L("返回", "Back") : L("关闭", "Close"))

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

/// The web view in the post sheet, with what the header needs to know about it.
@MainActor
final class PostPage: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var canGoBack = false
    @Published private(set) var title = L("帖子", "Post")
    /// Whether the page shows what was asked for yet (see `readyScript`).
    @Published private(set) var ready = false
    /// For X's composer: how tall its content is, down to its tool bar (see `composerScript`).
    @Published private(set) var contentHeight: CGFloat?
    /// The reply page could not show X's composer, even loaded again.
    @Published private(set) var failed = false
    /// The reply page (see `init(replies:)`): shown only once X's composer is there.
    private let replies: Bool
    private var watchdog: Task<Void, Never>?
    private var asked: URL?

    /// X's composer's top bar, hidden for the sheet's header to show its buttons: nil when there is no composer.
    @Published private(set) var composer: ComposerBar?

    struct ComposerBar: Equatable {
        /// X's send button's label ("回复", "全部回复"…) and whether X lets it be used yet.
        let send: String
        let canSend: Bool
        /// The label of X's Drafts button, if it has one.
        let drafts: String?
        /// Where X's tool bar's row is in the page, for the buttons to sit at its right end.
        let row: Row?

        struct Row: Equatable {
            let top: CGFloat
            let height: CGFloat
            /// From the right edge of the reply box to the page's.
            let trailing: CGFloat
        }
    }

    enum ComposerAction { case send, drafts }

    /// Clicks X's own (hidden) button.
    func composerAction(_ action: ComposerAction) {
        let selector = action == .send ? "[data-testid=\"tweetButton\"]" : "[data-x-reader-drafts]"
        webView.evaluateJavaScript("document.querySelector('\(selector)')?.click(); 0", in: nil, in: readerWorld)
    }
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

    [data-x-reader-composer-bar] { display: none !important; }
    /* The reply sheet is as tall as the composer, so X's page needs no scroll bar (it still scrolls if it must), and
       its page lets the sheet's Liquid Glass through. */
    html:has([data-x-reader-composer-bar]) { scrollbar-width: none; }
    html:has([data-x-reader-composer-bar]) body { background-color: transparent !important; }
    /* The reply being written, set apart from the post replied to; its tool bar leaves room at the right for the
       sheet's Drafts and Reply buttons, X's counter coming before them. */
    [data-x-reader-reply-box] {
        background-color: rgba(128, 128, 128, 0.12) !important;
        border-radius: 18px !important;
        margin-bottom: 4px !important;
    }
    html:has([data-x-reader-composer-bar]) [data-testid="toolBar"] { padding-right: 168px !important; }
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

    /// For the reply page: called once X has made the reply (see `replyWatchScript`).
    var onReplySent: () -> Void = {}

    /// Notes X's answer to a reply or post being made (its CreateTweet request, by fetch or XMLHttpRequest) and
    /// tells the app when X made it.
    private static let replyWatchScript = #"""
    (() => {
        const creates = url => /\/CreateTweet(?:\?|$)/.test(String(url || ''));
        const note = (status, text) => {
            let body = null;
            try { body = JSON.parse(text); } catch {}
            if (status >= 200 && status < 300 && body?.data?.create_tweet?.tweet_results?.result) {
                window.webkit.messageHandlers.xpgReplySent.postMessage(true);
            }
        };
        const fetchFirst = window.fetch;
        window.fetch = async function (input) {
            const response = await fetchFirst.apply(this, arguments);
            try {
                if (creates(typeof input === 'string' ? input : input?.url)) {
                    response.clone().text().then(text => note(response.status, text), () => {});
                }
            } catch {}
            return response;
        };
        const open = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function (method, url) {
            this.xpgUrl = url;
            return open.apply(this, arguments);
        };
        const send = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.send = function () {
            if (creates(this.xpgUrl)) {
                this.addEventListener('loadend', () => {
                    let text = '';
                    try { text = this.responseType === 'json' ? JSON.stringify(this.response) : this.responseText; } catch {}
                    note(this.status, text);
                });
            }
            return send.apply(this, arguments);
        };
    })();
    """#

    /// `replies`: the page kept for replies, which tells when X has made one.
    /// Hides X's composer's top bar (back, Drafts, Reply) for the sheet's header, and tells the app what its
    /// buttons say and how tall the composer is, down to its tool bar, whenever that changes (lines written, a picture
    /// added). The bar is the outermost element around X's send button that does not hold the text.
    private static let composerScript = """
    (() => {
        if (!['x.com', 'www.x.com'].includes(location.hostname)) return;
        let last = '', queued = false;
        const report = () => {
            queued = false;
            const composing = /^\\/(intent|compose)\\//.test(location.pathname) && !location.pathname.startsWith('/compose/articles');
            const editor = composing && document.querySelector('[data-testid="tweetTextarea_0"]');
            const button = editor && document.querySelector('[data-testid="tweetButton"]');
            for (const node of document.querySelectorAll('[data-x-reader-composer-bar]')) {
                if (!button || !node.contains(button)) node.removeAttribute('data-x-reader-composer-bar');
            }
            const state = {};
            // X's black (or white) page behind its composer, its tool bar's strip and the faint scrim over it all
            // let the sheet's Liquid Glass through (the page itself: see `css`).
            const tools = editor && document.querySelector('[data-testid="toolBar"]');
            // The reply being written (picture, text, tool bar) is set apart from the post replied to (see `css`).
            let box = null;
            if (tools) {
                box = editor;
                while (box.parentElement && box.parentElement !== document.body && !box.contains(tools)) box = box.parentElement;
                if (box.querySelector('[data-testid="User-Name"]')) box = null;
            }
            for (const node of document.querySelectorAll('[data-x-reader-reply-box]')) {
                if (node !== box) node.removeAttribute('data-x-reader-reply-box');
            }
            box?.setAttribute('data-x-reader-reply-box', '');
            if (editor) {
                for (const start of [editor, tools, document.querySelector('[data-testid="paywallScrim"]')]) {
                    for (let node = start; node && node !== document.body; node = node.parentElement) {
                        if (node === box) continue;
                        const fill = getComputedStyle(node).backgroundColor;
                        if (!/^rgba\\(.*,\\s*0\\)$/.test(fill)) node.style.setProperty('background-color', 'transparent', 'important');
                    }
                }
            }
            if (button) {
                let bar = button;
                while (bar.parentElement && bar.parentElement !== document.body && !bar.parentElement.contains(editor)) bar = bar.parentElement;
                bar.setAttribute('data-x-reader-composer-bar', '');
                const drafts = Array.from(bar.querySelectorAll('button, [role="button"], a'))
                    .find(node => !node.contains(button) && !button.contains(node) && /草稿|Drafts|未发送|Unsent/i.test(node.textContent));
                document.querySelector('[data-x-reader-drafts]')?.removeAttribute('data-x-reader-drafts');
                drafts?.setAttribute('data-x-reader-drafts', '');
                state.send = button.innerText.trim();
                state.replying = Boolean(document.querySelector('[data-testid="User-Name"], [data-testid="tweetText"]'));
                state.canSend = !(button.disabled || button.getAttribute('aria-disabled') === 'true');
                state.drafts = drafts ? drafts.innerText.trim() : '';
                const bottom = box ? box.getBoundingClientRect().bottom + 16
                    : tools ? tools.getBoundingClientRect().bottom + 12 : editor.getBoundingClientRect().bottom + 64;
                state.height = Math.ceil(bottom + window.scrollY);
                if (tools && box) {
                    const row = tools.getBoundingClientRect();
                    state.row = { top: Math.round(row.top), height: Math.round(row.height),
                        trailing: Math.round(document.documentElement.clientWidth - box.getBoundingClientRect().right + 12) };
                }
            }
            const key = JSON.stringify(state);
            if (key === last) return;
            last = key;
            window.webkit.messageHandlers.postComposer.postMessage(state);
        };
        const queue = () => {
            if (queued) return;
            queued = true;
            // Not an animation frame: the page gets none while out of sight, when a reply is got ready.
            setTimeout(report, 30);
        };
        new MutationObserver(queue).observe(document.documentElement, { childList: true, subtree: true, characterData: true,
            attributes: true, attributeFilter: ['aria-disabled', 'disabled'] });
        window.addEventListener('resize', queue);
        window.addEventListener('scroll', queue, { passive: true });
        queue();
    })();
    """

    init(replies: Bool = false) {
        self.replies = replies
        let controller = WKUserContentController()
        if replies {
            controller.addUserScript(WKUserScript(source: Self.replyWatchScript, injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: true, in: .page))
        }
        controller.addUserScript(WKUserScript(source: styleScript(Self.css, id: "x-reader-embedded"),
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: readerWorld))
        controller.addUserScript(WKUserScript(source: Self.readyScript, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: readerWorld))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController = controller
        // The reply page is laid out out of sight (a reply is got ready before its sheet opens) as wide as the sheet,
        // so what it shows and where it says X's tool bar is are right the moment the sheet opens.
        webView = WKWebView(frame: replies ? CGRect(x: 0, y: 0, width: 680, height: 420) : .zero, configuration: configuration)
        webView.customUserAgent = safariUserAgent
        super.init()
        webView.navigationDelegate = self
        // No white page before X paints its own background.
        webView.underPageBackgroundColor = .clear
        webView.setValue(false, forKey: "drawsBackground")
        // The reply page waits for X's composer instead (see `composerScript`): after eight seconds the ready script
        // shows the page as it is, which for the reply page was X stuck on its start screen.
        controller.add(ReadyHandler { [weak self] in
            guard let self else { return }
            self.started = true
            if !self.replies || (self.inSheet && self.composer != nil && self.webView.url == self.asked) { self.ready = true }
        }, contentWorld: readerWorld, name: "postReady")
        controller.addUserScript(WKUserScript(source: Self.composerScript, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: readerWorld))
        controller.add(ComposerHandler { [weak self] state in
            guard let self else { return }
            if let height = state["height"] as? Double, height > 0, height < 5000 { contentHeight = CGFloat(height) }
            if let send = state["send"] as? String {
                let drafts = state["drafts"] as? String ?? ""
                let row = (state["row"] as? [String: Double]).flatMap { row -> ComposerBar.Row? in
                    guard let top = row["top"], let height = row["height"], let trailing = row["trailing"], height > 0 else { return nil }
                    return ComposerBar.Row(top: top, height: height, trailing: trailing)
                }
                composer = ComposerBar(send: send.isEmpty ? L("回复", "Reply") : send, canSend: state["canSend"] as? Bool ?? false,
                                       drafts: drafts.isEmpty ? nil : drafts, row: row)
                // A reply's composer is shown once the post replied to is there too.
                if replies, inSheet, !ready, webView.url == asked,
                   state["replying"] as? Bool == true || webView.url?.query?.contains("in_reply_to") != true {
                    ready = true
                    failed = false
                }
            } else {
                composer = nil
            }
        }, contentWorld: readerWorld, name: "postComposer")
        if replies {
            controller.add(ReadyHandler { [weak self] in self?.onReplySent() }, contentWorld: .page, name: "xpgReplySent")
        }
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
        guard webView.url != url else { return }
        ready = false
        started = false
        contentHeight = nil
        composer = nil
        webView.load(URLRequest(url: url))
        if replies { watch(url) }
    }

    /// X sometimes stays on its start screen: if its composer is not there after seven seconds the page is loaded
    /// again past the cache, and if it still is not twelve seconds later the sheet says so and offers to try again.
    private func watch(_ url: URL) {
        asked = url
        failed = false
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            guard let self, !Task.isCancelled, !self.ready else { return }
            self.started = false
            self.webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, !self.ready else { return }
            self.failed = true
        }
    }

    /// Loads the reply asked for again, after it failed.
    func retry() {
        guard let asked else { return }
        ready = false
        failed = false
        started = false
        webView.load(URLRequest(url: asked, cachePolicy: .reloadIgnoringLocalCacheData))
        watch(asked)
    }

    static let restingPage = URL(string: "https://x.com/intent/post")!

    /// The reply the page shows, ready, having been taken there before the sheet asked (see `prepareReply`).
    private var prepared: URL?
    /// The last switch asked for; switches run one after another.
    private var switching: (url: URL, task: Task<Bool, Never>)?
    /// Whether the sheet shows the page.
    private var inSheet = false

    /// X has shown a composer since the page was last loaded (its ready message), so X is started in it and can be
    /// taken to another composer without loading again.
    private var started = false
    private var canSwitch: Bool { switching != nil || (started && !webView.isLoading) }

    /// Takes X to `url`'s composer through its own history (see `switchScript`), after any switch before it; says
    /// whether it is there. `clear` empties the composer first, and then only an empty one counts.
    private func switchTo(_ url: URL, clear: Bool = false) -> Task<Bool, Never> {
        if let switching, switching.url == url, !clear { return switching.task }
        let previous = switching?.task
        prepared = nil
        let task = Task { [weak self] () -> Bool in
            _ = await previous?.value
            guard let self else { return false }
            let target = url.path + (url.query.map { "?" + $0 } ?? "")
            let done = (try? await self.webView.callAsyncJavaScript(Self.switchScript, arguments: ["target": target, "clear": clear],
                                                                    contentWorld: .page) as? Bool) == true
            if self.switching?.url == url { self.switching = nil }
            if done, !clear { self.prepared = url }
            return done
        }
        switching = (url, task)
        return task
    }

    /// The pointer is on a card's reply button: X is taken to that reply's composer out of sight, so that a click
    /// shows it at once.
    func prepareReply(_ url: URL) {
        guard replies, !inSheet, prepared != url, switching?.url != url, canSwitch else { return }
        _ = switchTo(url)
    }

    /// Opens X's reply composer in the reply page: at once if it was prepared, else through X's history, which takes
    /// about a second rather than the two of loading X again; if X does not follow, or is not started, the page is
    /// loaded.
    func openReply(_ url: URL, onFailure: @escaping () -> Void) {
        self.onFailure = onFailure
        inSheet = true
        failed = false
        asked = url
        if prepared == url, switching == nil {
            ready = true
            return
        }
        ready = false
        guard canSwitch else { return load(url, onFailure: onFailure) }
        watch(url)
        let task = switchTo(url)
        Task {
            let done = await task.value
            guard inSheet, asked == url, !ready else { return }
            if done {
                ready = true
            } else {
                started = false
                webView.load(URLRequest(url: url))
            }
        }
    }

    /// The sheet closed: back to X's empty composer, out of sight until the next reply, X staying started. What was
    /// written is cleared first; if anything is left (a picture), the page is loaded instead.
    func reset() {
        inSheet = false
        watchdog?.cancel()
        failed = false
        ready = false
        asked = nil
        guard canSwitch else {
            contentHeight = nil
            composer = nil
            started = false
            webView.load(URLRequest(url: Self.restingPage))
            return
        }
        let task = switchTo(Self.restingPage, clear: true)
        Task {
            if await task.value == false, !inSheet {
                started = false
                webView.load(URLRequest(url: Self.restingPage))
            }
        }
    }

    /// X keeps its composer as it is when only the address's query changes, so it is first sent to an address it
    /// has nothing for, which takes the composer away, and then to the one asked for, which makes a new one (for a
    /// reply, with the post replied to). X also keeps what was written in a composer: `clear` empties it first.
    /// Says whether the composer (and the post replied to, or for `clear` an empty composer) is there within two
    /// and a half seconds.
    private static let switchScript = #"""
    if (!document.getElementById('react-root')) return false;
    const field = () => {
        const node = document.querySelector('[data-testid="tweetTextarea_0"]');
        return node && (node.isContentEditable ? node : node.querySelector('[contenteditable="true"]'));
    };
    const go = path => {
        history.pushState({}, '', path);
        dispatchEvent(new PopStateEvent('popstate', { state: {} }));
    };
    const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
    if (clear && field()?.innerText.trim()) {
        field().focus();
        document.execCommand('selectAll');
        document.execCommand('delete');
        await pause(150);
    }
    const started = Date.now();
    go('/i/xpostgrid-blank');
    await pause(60);
    go(target);
    const replying = target.includes('in_reply_to');
    while (Date.now() - started < 2500) {
        await pause(30);
        if (!field()) continue;
        if (replying && !document.querySelector('[data-testid="User-Name"], [data-testid="tweetText"]')) continue;
        await pause(120);
        if (clear) return !field()?.innerText.trim() && !document.querySelector('[data-testid="attachments"]');
        return true;
    }
    return false;
    """#

    /// A short title from the URL: a post, a profile (@name), or X.
    private static func title(for url: URL?) -> String {
        let parts = url?.pathComponents.filter { $0 != "/" } ?? []
        if parts.count >= 3, parts[1] == "status" { return parts.count > 3 ? L("帖子详情", "Post Details") : L("帖子", "Post") }
        if parts.count == 1, !["home", "explore", "notifications", "messages", "search"].contains(parts[0]) {
            return "@" + parts[0]
        }
        if parts.first == "search" { return L("搜索", "Search") }
        if parts.count >= 2, parts[0] == "compose", parts[1] == "articles" { return L("文章", "Article") }
        if parts.first == "compose", parts.contains("unsent") { return L("草稿", "Drafts") }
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

/// A post sheet with a page of its own, let go with the sheet.
struct FreshPostSheet: View {
    let request: PostRequest
    let maxHeight: CGFloat
    let onFailure: () -> Void
    let close: () -> Void
    @StateObject private var page = PostPage()

    var body: some View {
        PostSheet(request: request, page: page, maxHeight: maxHeight, onFailure: onFailure, close: close)
    }
}

/// Passes what the composer script reports on, as ReadyHandler does its "ready".
private final class ComposerHandler: NSObject, WKScriptMessageHandler {
    let action: @MainActor ([String: Any]) -> Void
    init(_ action: @escaping @MainActor ([String: Any]) -> Void) { self.action = action }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let state = message.body as? [String: Any] ?? [:]
        MainActor.assumeIsolated { action(state) }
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
