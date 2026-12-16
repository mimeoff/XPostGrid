import AppKit
import SwiftUI
import WebKit

/// The original post, opened from a card, in a sheet over the timeline. One Liquid Glass header replaces both the
/// old title row and X's own "← 帖子" bar: back (or close when there is nothing to go back to), the page title,
/// open in browser, and close.
struct PostSheet: View {
    let request: PostRequest
    @ObservedObject var page: PostPage
    /// The most the sheet may take: the window's size, less a margin.
    let maxSize: CGSize
    let onFailure: () -> Void
    let close: () -> Void
    @State private var keyMonitor: Any?
    @State private var headerHeight: CGFloat = 58

    /// As wide as X's column with a margin, narrower in a narrow window.
    private var width: CGFloat { min(680, max(360, maxSize.width)) }

    /// As tall as what it shows, within the window: a reply's is as tall as X's composer (the post replied to, the
    /// text, the tool bar) and grows with what is written in it; a post's as its conversation, growing as the
    /// replies come. A post opens as tall as the window allows, until its page says how tall it is.
    private var height: CGFloat {
        // What a kept page says before it shows this one is about the one before.
        let content = page.ready ? page.contentHeight : nil
        let wanted = headerHeight + (content ?? (request.reply ? 380 : .greatestFiniteMagnitude))
        return max(260, min(wanted, maxSize.height))
    }

    var body: some View {
        // The page stays hidden while X boots (a white page, its logo, a spinner, an empty composer that becomes the
        // reply a moment later) and fades in once what was asked for is on it; the sheet shows our spinner meanwhile.
        WebView(webView: page.webView)
            // X's Drafts and Reply at the right end of X's tool bar's row (see `composerScript`), wherever X shows its
            // composer: in a reply sheet, and in a post's when Reply is clicked on X's page.
            .overlay(alignment: .topTrailing) {
                if page.ready, let composer = page.composer, let row = composer.row {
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
            .frame(width: width, height: height)
            .animation(.smooth(duration: 0.2), value: height)
            .presentationBackground {
                if request.reply { Color.clear.glassEffect(.regular, in: .rect) } else { Color(nsColor: .windowBackgroundColor) }
            }
            .onAppear {
                if request.page == .fresh { page.load(request.url, onFailure: onFailure) } else { page.open(request.url, onFailure: onFailure) }
                page.replyMedia = request.media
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
                // A kept page is kept for the next post or reply, without what this one left in it.
                if request.page != .fresh { page.reset() }
            }
    }

    private var header: some View {
        GlassEffectContainer(spacing: 8) {
            if request.reply { replyHeader } else { postHeader }
        }
    }

    /// For X's composer, in place of its own top bar (hidden, see `composerScript`): close and the title; X's
    /// Drafts and Reply buttons are on its tool bar's row (see `replyButtons`).
    private var replyHeader: some View {
        HStack(spacing: 10) {
            closeButton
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
            roundButton("chevron.left", help: page.canGoBack ? L("返回", "Back") : L("关闭", "Close")) {
                if page.canGoBack { page.webView.goBack() } else { close() }
            }
            Text(page.title)
                .font(.headline)
                .lineLimit(1)
                .contentTransition(.opacity)
                .animation(.smooth(duration: 0.2), value: page.title)
            Spacer(minLength: 8)
            roundButton("safari", weight: .regular, help: L("在浏览器中打开", "Open in Browser")) {
                if let url = page.webView.url { NSWorkspace.shared.open(url) }
            }
            closeButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var closeButton: some View {
        roundButton("xmark", help: L("关闭（Esc）", "Close (Esc)"), action: close)
            .keyboardShortcut(.cancelAction)
    }

    private func roundButton(_ symbol: String, weight: Font.Weight = .semibold, help: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(weight))
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .help(help)
    }
}

/// The web view in the post sheet, with what the header needs to know about it.
@MainActor
final class PostPage: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var canGoBack = false
    @Published private(set) var title = L("帖子", "Post")
    /// Whether the page shows what was asked for yet (see `readyScript`).
    @Published private(set) var ready = false
    /// For X's composer: how tall its content is, down to its tool bar (see `composerScript`).
    @Published private(set) var contentHeight: CGFloat?
    /// The reply page could not show X's composer, even loaded again.
    @Published private(set) var failed = false
    /// X's composer's buttons, shown by the sheet on its tool bar's row: nil when there is no composer.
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

    /// Called once X has made a post here (see `replyWatchScript`), with the id of the post it replies to, if it does.
    var onReplySent: (String?) -> Void = { _ in }
    /// A post's page shows its conversation: the post's path, and the handles (lowercased) of those who answered it.
    var onRepliers: (String, Set<String>) -> Void = { _, _ in }

    let webView: WKWebView
    /// A page of its own for one sheet, or one kept for posts or for replies (see `init(kind:)`).
    enum Kind { case fresh, post, reply }
    private let kind: Kind
    private var replies: Bool { kind == .reply }
    private var kept: Bool { kind != .fresh }
    /// How many pages back the page had when it showed what the sheet asked for: back goes no further.
    private var historyStart = 0
    private var onFailure: () -> Void = {}
    private var observations: [NSKeyValueObservation] = []

    // A kept page's state (see `open`).
    /// The reply the sheet asked for.
    private var asked: URL?
    /// Whether the sheet shows the page.
    private var inSheet = false
    /// X has shown a composer since the page was last loaded, so it can be taken to another without loading again.
    private var started = false
    /// The reply the page shows, ready, having been taken there before the sheet asked (see `prepareReply`), and the
    /// address X showed it at (its composer's, not the reply's).
    private var prepared: (url: URL, page: URL?)?
    /// The reply page was loaded to rest, and goes on to the reply asked for once X has started there.
    private var openOnStart = false
    /// The last switch asked for; switches run one after another.
    private var switching: (url: URL, task: Task<Bool, Never>)?
    private var watchdog: Task<Void, Never>?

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
    /* The pictures of the post replied to, in place of X's pic.x.com link (see `composerScript`). */
    [data-x-reader-reply-media] { display: flex; gap: 6px; margin-top: 8px; max-width: 100%; }
    [data-x-reader-reply-media] img {
        flex: 0 1 auto; min-width: 0; max-width: 100%; height: 150px; object-fit: cover;
        border-radius: 14px; border: 1px solid rgba(128, 128, 128, 0.25);
    }
    [data-x-reader-reply-media][data-count="2"] img, [data-x-reader-reply-media][data-count="3"] img,
    [data-x-reader-reply-media][data-count="4"] img { flex: 1 1 0; height: 120px; }
    [data-x-reader-pic-link] { display: none !important; }
    """

    /// Says when the page is worth showing: the post (for an article its text, for a composer the composer) is there
    /// and the page has stopped changing for a moment. It gives up waiting after eight seconds and lets the page show
    /// as it is; the reply page waits for X's composer instead (see `composerScript`).
    private static let readyScript = """
    (() => {
        if (!['x.com', 'www.x.com'].includes(location.hostname)) return;
        const started = Date.now();
        let last = '', since = 0;
        const check = () => {
            const article = location.pathname.startsWith('/compose/articles/');
            const reply = !article && (location.pathname.startsWith('/intent/') || location.pathname.startsWith('/compose/'));
            // Where a kept page rests, X's page that doesn't exist: there once X has started.
            const resting = location.pathname === '/i/xpostgrid-blank';
            const key = document.querySelector(resting ? '[role="main"]' : article ? '[data-testid="twitterArticleReadView"]'
                : reply ? '[data-testid="tweetTextarea_0"]' : 'article[data-testid="tweet"]');
            // A post waits only for itself to settle, not for the replies coming in below it.
            const post = !article && !reply && !resting;
            const shape = key ? [post ? key.offsetHeight : document.documentElement.scrollHeight,
                Math.round(key.getBoundingClientRect().top), (post ? key : document).querySelectorAll('img').length].join() : '';
            if (shape !== last) { last = shape; since = Date.now(); }
            if ((key && Date.now() - since >= 300) || Date.now() - started > 8000) {
                // X's page (even its "page doesn't exist", where a kept page for posts rests) has a main part
                // once X started; the address tells a kept page which of its pages this was.
                window.webkit.messageHandlers.postReady.postMessage({
                    url: location.href, started: Boolean(document.querySelector('[role="main"]'))
                });
                return;
            }
            setTimeout(check, 50);
        };
        check();
    })();
    """

    /// Notes X's answer to a reply or post being made (its CreateTweet request, by fetch or XMLHttpRequest) and
    /// tells the app when X made it.
    private static let replyWatchScript = #"""
    (() => {
        const creates = url => /\/CreateTweet(?:\?|$)/.test(String(url || ''));
        const note = (status, text) => {
            let body = null;
            try { body = JSON.parse(text); } catch {}
            const made = body?.data?.create_tweet?.tweet_results?.result;
            if (status >= 200 && status < 300 && made) {
                // The post it answers, if it is a reply.
                const to = (made.tweet || made).legacy?.in_reply_to_status_id_str;
                window.webkit.messageHandlers.xpgReplySent.postMessage(typeof to === 'string' ? to : '');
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
            // X shows the post replied to as text, its pictures a pic.x.com link: the app's copy of them, in place
            // of the link, under the text (outside the reply being written).
            const media = composing && editor ? (globalThis.xpgReplyMedia || []) : [];
            const shown = document.querySelector('[data-x-reader-reply-media]');
            const text = media.length ? Array.from(document.querySelectorAll('[data-testid="tweetText"]'))
                .find(node => !box || !box.contains(node)) : null;
            if (text) {
                for (const link of text.querySelectorAll('a')) {
                    if (/^(https?:\\/\\/)?pic\\.(x|twitter)\\.com\\//.test(link.textContent.trim())) link.setAttribute('data-x-reader-pic-link', '');
                }
                const key = media.join(' ');
                if (!shown || shown.dataset.key !== key || shown.previousElementSibling !== text) {
                    shown?.remove();
                    const strip = document.createElement('div');
                    strip.setAttribute('data-x-reader-reply-media', '');
                    strip.dataset.key = key;
                    strip.dataset.count = String(Math.min(media.length, 4));
                    for (const url of media.slice(0, 4)) {
                        const image = document.createElement('img');
                        image.src = url;
                        image.addEventListener('load', queue);
                        strip.appendChild(image);
                    }
                    text.after(strip);
                }
            } else {
                shown?.remove();
            }
            state.media = media.length;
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
            // A post's page: how tall its conversation is (X's list of it, which is as tall as all of it, even
            // the part X keeps off the page), for the sheet to be no taller.
            if (!composing && /^\\/[^/]+\\/status\\/\\d+\\/?$/.test(location.pathname)) {
                const list = document.querySelector('[data-testid="primaryColumn"] [data-testid="cellInnerDiv"]')?.parentElement;
                if (list) state.height = Math.ceil(list.getBoundingClientRect().bottom + window.scrollY + 12);
                // Who answered the post in its conversation (the posts below it), so the app can tell the
                // account's own reply is there.
                state.path = location.pathname.replace(/\\/$/, '');
                // The post itself is the article whose time links to this page; the posts above it are what it answers.
                const articles = Array.from(document.querySelectorAll('article[data-testid="tweet"]'));
                const focal = articles.findIndex(article => Array.from(article.querySelectorAll('a[href] time'))
                    .some(time => time.parentElement.getAttribute('href').toLowerCase() === state.path.toLowerCase()));
                state.repliers = (focal >= 0 ? articles.slice(focal + 1) : [])
                    .map(article => Array.from(article.querySelectorAll('[data-testid="User-Name"] a[href^="/"]'))
                        .map(link => link.getAttribute('href').slice(1).toLowerCase())
                        .find(handle => /^[a-z0-9_]{1,15}$/.test(handle)))
                    .filter(Boolean).slice(0, 40);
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

    /// `kind`: a page for one sheet, or a kept one that is taken from post to post (or reply to reply) through X's
    /// history, X staying started; the one kept for replies waits for X's composer and tells when X made a reply.
    init(kind: Kind = .fresh) {
        self.kind = kind
        let controller = WKUserContentController()
        // Only in the reply page: X takes fetch and XMLHttpRequest changed in its own pages for a privacy extension
        // and shows its error page instead of the post (a post's page tells its replies by what it shows instead,
        // see `onRepliers`).
        if kind == .reply {
            controller.addUserScript(WKUserScript(source: Self.replyWatchScript, injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: true, in: .page))
        }
        for source in [styleScript(Self.css, id: "x-reader-embedded"), Self.readyScript, Self.composerScript] {
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true,
                                                  in: readerWorld))
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController = controller
        // The reply page is laid out out of sight (a reply is got ready before its sheet opens) as wide as the sheet,
        // so what it shows and where it says X's tool bar is are right the moment the sheet opens.
        webView = WKWebView(frame: kind != .fresh ? CGRect(x: 0, y: 0, width: 680, height: 420) : .zero, configuration: configuration)
        webView.customUserAgent = safariUserAgent
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        // No white page before X paints its own background.
        webView.underPageBackgroundColor = .clear
        webView.setValue(false, forKey: "drawsBackground")
        controller.add(MessageHandler { [weak self] body in self?.pageReady(body as? [String: Any] ?? [:]) },
                       contentWorld: readerWorld, name: "postReady")
        controller.add(MessageHandler { [weak self] body in self?.composerChanged(body as? [String: Any] ?? [:]) },
                       contentWorld: readerWorld, name: "postComposer")
        if replies {
            controller.add(MessageHandler { [weak self] body in
                self?.onReplySent((body as? String).flatMap { $0.isEmpty ? nil : $0 })
            }, contentWorld: .page, name: "xpgReplySent")
        }
        observations = [
            webView.observe(\.canGoBack) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateBack() }
            },
            webView.observe(\.url) { [weak self] webView, _ in
                MainActor.assumeIsolated {
                    self?.title = Self.title(for: webView.url)
                    self?.updateBack()
                }
            }
        ]
    }

    /// The ready script's message: what was asked for is on the page (or it gave up waiting), and whether X started.
    /// A kept page heeds it only from the page the sheet asked for: the one it rested on can send it as late as
    /// the next one starts loading.
    private func pageReady(_ message: [String: Any]) {
        if kind == .fresh { return ready = true }
        guard (message["url"] as? String).flatMap(URL.init(string:)) == webView.url else { return }
        if message["started"] as? Bool == true { started = true }
        if replies, openOnStart, started, inSheet, let asked {
            openOnStart = false
            let task = switchTo(asked)
            Task {
                // Not there: the watchdog loads the page again, once (see `watch`).
                if await task.value, inSheet, self.asked == asked, !ready { showAsked() }
            }
            return
        }
        guard inSheet, webView.url == asked else { return }
        if kind == .post || composer != nil { showAsked() }
    }

    /// The page shows what the sheet asked for: back goes no further than this.
    private func showAsked() {
        #if DEBUG_PROBE
        if !replies { DebugProbe.time("shown") }
        #endif
        ready = true
        historyStart = webView.backForwardList.backList.count
        updateBack()
    }

    private func updateBack() {
        canGoBack = webView.canGoBack && webView.backForwardList.backList.count > historyStart
    }

    /// The pictures of the post the sheet is about, which the page shows under the post replied to in X's composer
    /// (see `composerScript`); put again when the page has lost them (X loaded again).
    var replyMedia: [String] = [] {
        didSet { applyReplyMedia() }
    }

    private func applyReplyMedia() {
        Task {
            _ = try? await webView.callAsyncJavaScript(
                "globalThis.xpgReplyMedia = media; window.dispatchEvent(new Event('resize'));",
                arguments: ["media": replyMedia], contentWorld: readerWorld)
        }
    }

    private func composerChanged(_ state: [String: Any]) {
        if let path = state["path"] as? String, let repliers = state["repliers"] as? [String], !repliers.isEmpty {
            onRepliers(path, Set(repliers))
        }
        if state["send"] != nil, (state["media"] as? Int ?? 0) != replyMedia.count { applyReplyMedia() }
        if let height = state["height"] as? Double, height > 0, height < 5000 { contentHeight = CGFloat(height) }
        guard let send = state["send"] as? String else {
            composer = nil
            return
        }
        let drafts = state["drafts"] as? String ?? ""
        let row = (state["row"] as? [String: Double]).flatMap { row -> ComposerBar.Row? in
            guard let top = row["top"], let height = row["height"], let trailing = row["trailing"], height > 0 else { return nil }
            return ComposerBar.Row(top: top, height: height, trailing: trailing)
        }
        composer = ComposerBar(send: send.isEmpty ? L("回复", "Reply") : send, canSend: state["canSend"] as? Bool ?? false,
                               drafts: drafts.isEmpty ? nil : drafts, row: row)
        started = true
        // A reply's composer is shown once the post replied to is there too.
        if replies, inSheet, !ready, asked != nil, switching == nil, state["replying"] as? Bool == true,
           webView.url?.path.hasPrefix("/compose/") == true {
            showAsked()
            failed = false
        }
    }

    func load(_ url: URL, onFailure: @escaping () -> Void) {
        self.onFailure = onFailure
        if replies {
            watch(url)
            return startForReply()
        }
        guard webView.url != url else { return }
        loadPage(url)
    }

    /// X no longer opens a reply's composer from its address (it shows an empty one for a new post), so the reply page
    /// is loaded to rest and taken from there to the post, whose Reply opens it (see `switchScript`).
    private func startForReply(fresh: Bool = false) {
        openOnStart = true
        loadPage(restingPage, fresh: fresh)
    }

    /// Loads X in the page, which starts it again: what was known about the page before goes.
    private func loadPage(_ url: URL, fresh: Bool = false) {
        #if DEBUG_PROBE
        if !replies { DebugProbe.time("load whole page \(url.path)") }
        #endif
        ready = false
        started = false
        prepared = nil
        contentHeight = nil
        composer = nil
        webView.load(URLRequest(url: url, cachePolicy: fresh ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy))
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
            self.startForReply(fresh: true)
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, !self.ready else { return }
            self.failed = true
        }
    }

    /// Loads the reply asked for again, after it failed.
    func retry() {
        guard let asked else { return }
        watch(asked)
        startForReply(fresh: true)
    }

    /// Where a kept page waits, out of sight: an address X has nothing for.
    private let restingPage = URL(string: "https://x.com/i/xpostgrid-blank")!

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
            if done, !clear { self.prepared = (url, self.webView.url) }
            return done
        }
        switching = (url, task)
        return task
    }

    /// The pointer is on a card's reply button: X is taken to that reply's composer out of sight, so that a click
    /// shows it at once.
    func prepareReply(_ url: URL) {
        guard replies, !inSheet, prepared?.url != url, switching?.url != url, canSwitch else { return }
        _ = switchTo(url)
    }

    /// Opens a post, or X's reply composer, in a kept page: a reply at once if it was prepared, else through X's
    /// history, which takes about a second rather than the three to five of starting X in a page; if X does not
    /// follow, or is not started, the page is loaded.
    func open(_ url: URL, onFailure: @escaping () -> Void) {
        self.onFailure = onFailure
        inSheet = true
        failed = false
        asked = url
        if let prepared, prepared.url == url, switching == nil, webView.url == prepared.page, composer != nil {
            showAsked()
            return
        }
        ready = false
        openOnStart = false
        #if DEBUG_PROBE
        if !replies { DebugProbe.time("open, can switch: \(canSwitch), started: \(started), loading: \(webView.isLoading)") }
        #endif
        guard canSwitch else {
            // Resting, loaded, but not known to be started: the ready script waits on X's page out of sight, which
            // may get no time to run while it has never been shown. X is asked directly.
            guard !webView.isLoading, webView.url == restingPage else { return load(url, onFailure: onFailure) }
            Task {
                let main = (try? await webView.evaluateJavaScript("Boolean(document.querySelector('[role=\"main\"]'))")) as? Bool
                guard inSheet, asked == url, !ready else { return }
                if main == true {
                    started = true
                    open(url, onFailure: onFailure)
                } else {
                    load(url, onFailure: onFailure)
                }
            }
            return
        }
        if replies { watch(url) }
        #if DEBUG_PROBE
        if !replies { DebugProbe.time("switch through X's history") }
        #endif
        let task = switchTo(url)
        Task {
            let done = await task.value
            #if DEBUG_PROBE
            if !replies { DebugProbe.time("switch done: \(done)") }
            #endif
            // The watchdog may have loaded the page meanwhile, which also ends the switch.
            guard inSheet, asked == url, !ready, done || !webView.isLoading else { return }
            // A reply not there: the watchdog loads the page again, once (see `watch`).
            if done { showAsked() } else if !replies { loadPage(url) }
        }
    }

    /// The sheet closed: back to the resting page, out of sight until the next post or reply, X staying started (a
    /// video playing stops). What was written in a reply is cleared first; if anything is left (a picture), the page
    /// is loaded instead.
    func reset() {
        inSheet = false
        openOnStart = false
        replyMedia = []
        watchdog?.cancel()
        failed = false
        ready = false
        asked = nil
        guard canSwitch else { return loadPage(restingPage) }
        let task = switchTo(restingPage, clear: replies)
        Task {
            if await task.value == false, !inSheet { loadPage(restingPage) }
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
    if (target === '/i/xpostgrid-blank') return true;
    await pause(60);
    // A reply: X shows an empty composer for a new post at a reply's address, so it goes to the post replied to
    // and its Reply opens the composer, with the post in it.
    const replyTo = target.match(/[?&]in_reply_to=(\d+)/)?.[1];
    if (replyTo) {
        go('/i/status/' + replyTo);
        let own = null;
        while (!own && Date.now() - started < 5000) {
            await pause(40);
            own = document.querySelector(`article[data-testid="tweet"] a[href*="/status/${replyTo}"]`)?.closest('article');
        }
        const button = own?.querySelector('[data-testid="reply"]');
        if (!button || button.disabled || button.getAttribute('aria-disabled') === 'true') return false;
        button.click();
        while (Date.now() - started < 7000) {
            await pause(40);
            if (!location.pathname.startsWith('/compose/') || !field()) continue;
            if (!document.querySelector('[data-testid="tweetButton"]')) continue;
            if (!document.querySelector('[data-testid="User-Name"], [data-testid="tweetText"]')) continue;
            await pause(120);
            return true;
        }
        return false;
    }
    go(target);
    // A post: its own post is on the page (its time links to it) and has been still for a moment, its own pictures
    // in sight (its author's, its photos) come, or waited for no more than 0.4 s, after which they come in as it
    // shows (a link's picture can take two seconds more, the author's one); past three seconds, its own post is
    // enough. The replies below it are not waited for either: they come in as it shows. X's "Something went
    // wrong" instead: the page is loaded (see `open`).
    const post = target.match(/^\/[^/]+\/status\/(\d+)/)?.[1];
    let shape = '', still = 0, found = 0;
    while (post && Date.now() - started < 3000) {
        await pause(40);
        const main = document.querySelector('[role="main"]');
        const own = document.querySelector(`article[data-testid="tweet"] a[href*="/status/${post}"]`)?.closest('article');
        if (!own) {
            if (main && /出错了|出錯了|Something went wrong|Algo salió mal|問題が発生/.test(main.innerText)) return false;
            continue;
        }
        found ||= Date.now();
        const pictures = Array.from(own.querySelectorAll('img'))
            .filter(image => image.getBoundingClientRect().top < innerHeight);
        const loaded = pictures.every(image => image.complete) || Date.now() - found >= 400;
        const next = [own.offsetHeight, pictures.length, loaded].join();
        if (next !== shape) {
            shape = next;
            still = Date.now();
            continue;
        }
        if (loaded && Date.now() - still >= 150) return true;
    }
    if (post) return Boolean(document.querySelector(`article[data-testid="tweet"] a[href*="/status/${post}"]`));
    while (Date.now() - started < 2500) {
        await pause(30);
        if (!field()) continue;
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

    /// X's buttons for adding a photo or video to a reply, or to a post written from the sheet.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void) {
        FilePicker.choose(parameters, for: webView, completion: completionHandler)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        // A kept page loads out of sight too (resting, warming up): it says so only in its sheet; for a reply with
        // Try Again.
        if replies {
            if inSheet { failed = true }
            return
        }
        if kept, !inSheet { return }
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
    let maxSize: CGSize
    let onFailure: () -> Void
    let close: () -> Void
    @StateObject private var page = PostPage()

    var body: some View {
        PostSheet(request: request, page: page, maxSize: maxSize, onFailure: onFailure, close: close)
    }
}

/// Passes a page's message on without the content controller keeping the page alive.
private final class MessageHandler: NSObject, WKScriptMessageHandler {
    let action: @MainActor (Any) -> Void
    init(_ action: @escaping @MainActor (Any) -> Void) { self.action = action }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        MainActor.assumeIsolated { action(body) }
    }
}
