import AppKit
import WebKit

/// A notification read from X's notifications page, for a pop-up card.
struct XNotice: Identifiable, Equatable, Codable {
    enum Kind: String, Codable {
        case like, repost, follow, reply, mention, other
    }

    struct Actor: Equatable, Codable {
        let name: String
        let avatar: URL?
    }

    /// The notification's key on X's page (its text and time), so one is shown once.
    let id: String
    let kind: Kind
    /// X's colour for its icon, as "rgb(r, g, b)", for a kind the app has no colour of its own for.
    let tint: String
    let actors: [Actor]
    /// What happened, as X words it ("Mr.Wang 喜欢了你的回复"), or for a reply or mention the author's name.
    let headline: String
    /// The post it is about, or the reply's text.
    let excerpt: String
    let time: Date?
    /// Where it leads on X: a post, or a profile; none for X's grouped notifications, opened on X's list.
    let link: String?

    /// A reply or mention of a post, which can be answered.
    var canReply: Bool {
        (kind == .reply || kind == .mention)
            && link?.range(of: #"^/[A-Za-z0-9_]+/status/\d+$"#, options: .regularExpression) != nil
    }
}

/// Reads the newest notifications from X's notifications page, loaded in a web view of its own that is never shown
/// and is let go as soon as it has been read.
///
/// X marks every notification read when its page opens (a POST to …/notifications/all/last_seen_cursor.json), which
/// would clear the unread count behind the user's back: in this web view that request is blocked, and so are
/// videos and fonts, which nothing sees (pictures load: X renders a profile picture only once it has loaded).
@MainActor
final class NotificationFetcher: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var reading = false
    private static var rules: WKContentRuleList?

    private static let page = URL(string: "https://x.com/notifications")!

    private static let rulesJSON = #"""
    [
        { "trigger": { "url-filter": "last_seen_cursor" }, "action": { "type": "block" } },
        { "trigger": { "url-filter": ".*", "resource-type": ["media", "font"] }, "action": { "type": "block" } }
    ]
    """#

    /// The newest notifications, newest first; none if X's page could not be read (signed out, offline, too slow).
    /// One read at a time: a call while one runs gets none.
    ///
    /// The app reads the page every 0.4 seconds rather than the page reporting back: WebKit slows the timers of a
    /// page no one sees, which could keep it from ever reporting.
    func fetch() async -> [XNotice] {
        guard !reading else { return [] }
        reading = true
        defer {
            reading = false
            close()
        }
        guard let rules = await Self.ruleList() else { return [] }

        let controller = WKUserContentController()
        controller.add(rules)
        controller.addUserScript(WKUserScript(source: Self.readScript, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: readerWorld))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController = controller
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        // Tall enough for X to render its first notifications.
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 1600), configuration: configuration)
        view.customUserAgent = safariUserAgent
        view.navigationDelegate = self
        webView = view
        view.load(URLRequest(url: Self.page))

        // Read once X's list has stopped changing for a moment and its first notifications have their pictures
        // (X may swap a picture's address as it loads, so those are waited for three seconds at most); after
        // twenty seconds whatever is there is read. Until then only the list's shape is read, not its notifications.
        let started = ContinuousClock.now
        var last = "", since = ContinuousClock.now
        while ContinuousClock.now - started < .seconds(20) {
            try? await Task.sleep(for: .milliseconds(400))
            guard let page = webView, page === view else { return [] }
            guard let state = await read(page, full: false),
                  let shape = state["shape"] as? String, let count = state["count"] as? Int else { continue }
            if shape != last { last = shape; since = .now }
            let quiet = ContinuousClock.now - since
            if count > 0, quiet >= .milliseconds(600), (state["pictures"] as? Bool == true || quiet >= .seconds(3)) { break }
        }
        guard let page = webView, page === view, let state = await read(page, full: true) else { return [] }
        return Self.notices(from: state["items"] ?? [])
    }

    private func read(_ page: WKWebView, full: Bool) async -> [String: Any]? {
        try? await page.callAsyncJavaScript("return globalThis.readNotices?.(full) ?? null", arguments: ["full": full],
                                            contentWorld: readerWorld) as? [String: Any]
    }

    /// Lets the page go (it ends the read too: the loop above stops once its page is gone).
    private func close() {
        guard let webView else { return }
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeAllUserScripts()
        self.webView = nil
    }

    private static func ruleList() async -> WKContentRuleList? {
        if let rules { return rules }
        let compiled = await withCheckedContinuation { continuation in
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "XPostGridNotificationFetch", encodedContentRuleList: rulesJSON) { list, error in
                if let error { NSLog("XPostGrid: notification rules failed: \(error)") }
                continuation.resume(returning: list)
            }
        }
        rules = compiled
        return compiled
    }

    // MARK: Navigation

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // Only X's notifications page itself; X sending it to sign in, or anywhere else, ends the read.
        guard navigationAction.targetFrame?.isMainFrame != false else { return decisionHandler(.allow) }
        let url = navigationAction.request.url
        if isXURL(url), url?.path == Self.page.path {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            close()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        close()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        close()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        close()
    }

    // MARK: Reading

    private static func notices(from body: Any) -> [XNotice] {
        guard let items = body as? [[String: Any]] else { return [] }
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plainDates = ISO8601DateFormatter()
        return items.prefix(20).compactMap { item in
            guard let id = item["key"] as? String, id.count <= 4000,
                  let headline = item["headline"] as? String, !headline.isEmpty else { return nil }
            let actors = (item["actors"] as? [[String: Any]] ?? []).prefix(3).map { actor in
                XNotice.Actor(name: String((actor["name"] as? String ?? "").prefix(60)),
                              avatar: (actor["avatar"] as? String).flatMap(URL.init(string:)).flatMap {
                                  $0.scheme == "https" ? $0 : nil
                              })
            }
            let time = (item["time"] as? String).flatMap { dates.date(from: $0) ?? plainDates.date(from: $0) }
            let link = (item["link"] as? String).flatMap { $0.hasPrefix("/") && !$0.hasPrefix("//") && $0.count <= 200 ? $0 : nil }
            return XNotice(id: id, kind: XNotice.Kind(rawValue: item["kind"] as? String ?? "") ?? .other,
                           tint: String((item["tint"] as? String ?? "").prefix(40)), actors: Array(actors),
                           headline: String(headline.prefix(200)), excerpt: String((item["excerpt"] as? String ?? "").prefix(280)),
                           time: time, link: link)
        }
    }

    /// Gives the page readNotices(): X's notifications in the list's order, with what the app needs to tell whether
    /// the list has settled. X's grouped notifications ("A and 3 others liked your post") are an
    /// article[data-testid="notification"] with its icon first; replies and mentions are the post itself.
    private static let readScript = #"""
    (() => {
        if (!['x.com', 'www.x.com'].includes(location.hostname)) return;
        const origins = ['https://x.com', 'https://www.x.com'];
        const clean = text => (text || '').replace(/\s+/g, ' ').trim();
        const pathOf = link => {
            const url = URL.parse(link.href);
            return url && origins.includes(url.origin) ? url.pathname.replace(/\/$/, '') : null;
        };
        // A profile picture: its img, or the background X paints it with.
        const avatarOf = container => container?.querySelector('img')?.src ||
            /url\("?([^")]+)"?\)/.exec(container?.querySelector('[style*="background-image"]')?.style.backgroundImage || '')?.[1] || '';
        const listY = node => {
            const cell = node.closest('[data-testid="cellInnerDiv"]');
            const y = /translateY\((-?[\d.]+)px\)/.exec(cell?.style.transform || '');
            return y ? Number(y[1]) : node.getBoundingClientRect().top + window.scrollY;
        };
        const kindOf = icon => {
            const d = icon?.querySelector('path')?.getAttribute('d') || '';
            const [r, g, b] = (getComputedStyle(icon || document.body).color.match(/\d+/g) || []).map(Number);
            if (d.startsWith('M20.884 13.19')) return 'like';
            if (d.startsWith('M17.863 13.44')) return 'follow';
            if (d.startsWith('M4.75 3.79') || (g > 150 && r < 60 && b < 150)) return 'repost';
            return 'other';
        };
        const read = node => {
            const time = node.querySelector('time[datetime]');
            const tweetText = node.querySelector('[data-testid="tweetText"]');
            const excerpt = clean(tweetText?.innerText).slice(0, 280);
            const avatars = Array.from(node.querySelectorAll('[data-testid^="UserAvatar-Container-"]')).slice(0, 3);
            if (node.matches('article[data-testid="tweet"]')) {
                const name = clean(node.querySelector('[data-testid="User-Name"]')?.innerText.split('\n')[0]);
                const status = Array.from(node.querySelectorAll('a[href]'), pathOf)
                    .find(path => path && /^\/[A-Za-z0-9_]+\/status\/\d+$/.test(path));
                if (!name || !status) return null;
                // A reply names the account it answers above its text; a mention has it in the text.
                const me = document.querySelector('[data-testid="AppTabBar_Profile_Link"]')?.getAttribute('href');
                const reply = Boolean(me) && Array.from(node.querySelectorAll('a[href]')).some(link =>
                    pathOf(link) === me && !link.closest('[data-testid="tweetText"], [data-testid="User-Name"]'));
                return {
                    key: status + ' ' + (time?.dateTime || ''), kind: reply ? 'reply' : 'mention', tint: '',
                    actors: [{ name, avatar: avatarOf(avatars[0]) }],
                    headline: name, excerpt, time: time?.dateTime || '', link: status
                };
            }
            const icon = node.querySelector('svg');
            let headline = node.innerText;
            if (tweetText?.innerText) headline = headline.replace(tweetText.innerText, '');
            if (time?.innerText) headline = headline.replace(time.innerText, '');
            headline = clean(headline).replace(/\s*·\s*$/, '');
            if (!headline) return null;
            const kind = kindOf(icon);
            const handles = avatars.map(avatar => avatar.dataset.testid.slice('UserAvatar-Container-'.length));
            const status = Array.from(node.querySelectorAll('a[href]'), pathOf)
                .find(path => path && /^\/[A-Za-z0-9_]+\/status\/\d+$/.test(path));
            return {
                key: JSON.stringify([headline, excerpt, time?.dateTime || '']), kind,
                tint: icon ? getComputedStyle(icon).color : '',
                actors: avatars.map((avatar, i) => ({ name: handles[i], avatar: avatarOf(avatar) })),
                headline, excerpt, time: time?.dateTime || '',
                link: status || (kind === 'follow' && handles.length === 1 ? '/' + handles[0] : null)
            };
        };
        globalThis.readNotices = full => {
            const column = document.querySelector('[data-testid="primaryColumn"]');
            const nodes = column ? Array.from(column.querySelectorAll('article[data-testid="tweet"], article[data-testid="notification"]'))
                .filter(node => !(node.matches('[data-testid="tweet"]') && node.closest('[data-testid="notification"]'))) : [];
            return {
                count: nodes.length,
                shape: nodes.length + ':' + nodes.slice(0, 12).map(node => node.innerText.length).join(),
                pictures: nodes.slice(0, 5).every(node =>
                    Array.from(node.querySelectorAll('[data-testid^="UserAvatar-Container-"]')).every(avatarOf)),
                items: full ? nodes.map(node => ({ node, y: listY(node) })).sort((a, b) => a.y - b.y)
                    .slice(0, 20).map(({ node }) => read(node)).filter(Boolean) : []
            };
        };
    })();
    """#
}
