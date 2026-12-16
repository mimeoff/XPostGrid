import AppKit
import SwiftUI
import Translation
import WebKit

@MainActor
final class ReaderModel: NSObject, ObservableObject {
    @Published private(set) var topics: [Topic] = []
    /// The signed-in account's followers and following, recorded as X's lists of them pass by.
    let relations = RelationStore()
    /// The account's replies, as X's pages sent them (see ReplyLog).
    let replyLog = ReplyLog()
    /// A tab of the app's own shown over X's page, from the toolbar's topics: the relations tab of the account's
    /// own profile, or the workbench of the home page.
    @Published private(set) var nativeTab: NativeTab?
    var relationsShown: Bool { nativeTab == .relations }
    var repliesShown: Bool { nativeTab == .replies }
    var workbenchShown: Bool { nativeTab == .workbench }
    /// The workbench was asked for from the sidebar on another page: it opens once X has gone to the home page.
    private var workbenchRequested = false

    /// The signed-in account's handle, from X's navigation.
    var ownHandle: String? {
        navItems.first(where: \.profile)?.path.split(separator: "/").first.map(String.init)
    }

    /// The topics in the toolbar: X's, and on the account's own profile the relations and replies tabs after them.
    /// The workbench is opened from the sidebar instead, and the toolbar shows no topics over it: they are the
    /// timeline's.
    var shownTopics: [Topic] {
        if workbenchShown { return [] }
        guard let path = currentPath, !topics.isEmpty else { return topics }
        let tabs = nativeTabs(for: path).filter { $0 != .workbench }
        guard !tabs.isEmpty else { return topics }
        let base = nativeTab != nil
            ? topics.map { Topic(id: $0.id, label: $0.label, selected: false, group: $0.group, description: $0.description) }
            : topics
        return base + tabs.map { Topic(id: $0.rawValue, label: $0.label, selected: nativeTab == $0, group: nil,
                                       description: $0.description) }
    }

    /// The app's own tabs on a page of X, which stay open only there: the workbench on the home page (from the
    /// sidebar), the relations and the replies on the account's own profile (from the toolbar).
    private func nativeTabs(for path: String) -> [NativeTab] {
        if path == "/home" { return [.workbench] }
        if isOwnProfile(path) { return [.relations, .replies] }
        return []
    }
    @Published private(set) var moreItems: [String] = []
    /// X's own left navigation, as the page last read it.
    @Published private(set) var navItems: [NavItem] = []
    /// The path of the X page shown, for the sidebar's selection.
    @Published private(set) var currentPath: String?
    /// Someone's profile opened from another page (a card of a person, a name in a post), or X's editor for an
    /// article opened from the list of articles: back returns from it.
    @Published private(set) var canGoBack = false
    /// On a page opened from the creator studio (analytics and its tabs, inspiration…): Back goes to the studio.
    private var fromStudio = false
    var backToStudio: Bool { fromStudio }
    @Published private(set) var active: Destination? = .home
    @Published private(set) var status = ""
    @Published private(set) var cardsEnabled = true { didSet { coverChanged() } }
    @Published var post: PostRequest? {
        didSet {
            // A notification opened from the workbench's queue leaves it once its sheet is closed: dealt with.
            if post == nil, let id = openedNotice {
                openedNotice = nil
                workbench.discardNotice(id)
            }
        }
    }
    /// The notification from the workbench's queue whose sheet is open.
    private var openedNotice: String?
    /// X's reply composer, in a page of its own that is kept: a reply opens in it in a sheet over the cards, at
    /// once, and X's page under the cards is left as it is. Started a little after launch.
    /// A post, opened from a card, in a page of its own that is kept, like the reply page: X is not started again
    /// for each one.
    private(set) lazy var postPage: PostPage = {
        let page = PostPage(kind: .post)
        page.onReplySent = { [weak self] to in self?.answered(to) }
        // A post opened (from a notification) that the account has answered already: dealt with.
        page.onRepliers = { [weak self] path, repliers in
            guard let self, let own = self.ownHandle?.lowercased(), repliers.contains(own) else { return }
            self.answered(path.split(separator: "/").last.map(String.init))
        }
        return page
    }()
    private(set) lazy var replyPage: PostPage = {
        let page = PostPage(kind: .reply)
        page.onReplySent = { [weak self] to in
            self?.answered(to)
            self?.replySent()
        }
        return page
    }()
    /// Set while the system should offer a translation language pack download.
    @Published var translationDownload: TranslationSession.Configuration?
    @Published var sidebarVisible: Bool {
        didSet { UserDefaults.standard.set(sidebarVisible, forKey: "sidebarVisible") }
    }
    /// Native SwiftUI cards in Liquid Glass instead of the web cards.
    /// The window toolbar is hidden while the cards are scrolled down.
    @Published private(set) var toolbarHidden = false

    /// When the toolbar last appeared or went away: its height moves the content, which is not the user scrolling.
    private(set) var toolbarChanged = Date.distantPast

    func setToolbarHidden(_ hidden: Bool) {
        guard hidden != toolbarHidden else { return }
        toolbarChanged = Date()
        withAnimation(.smooth(duration: 0.25)) { toolbarHidden = hidden }
    }

    @Published var nativeCards: Bool {
        didSet {
            UserDefaults.standard.set(nativeCards, forKey: "nativeCards")
            send("reader:native-mode", [nativeCards])
            coverChanged()
        }
    }
    /// What the page script last sent for the native cards.
    /// From launch until the first posts arrive: the native cards show placeholders over the still blank page.
    /// Ends early when X goes somewhere else (sign-in) or takes too long, so its page is never hidden for good.
    @Published private(set) var startingUp = true { didSet { coverChanged() } }
    @Published private(set) var feed = Feed() {
        didSet {
            if startingUp, feed.visible, !feed.posts.isEmpty { startingUp = false }
            // Transparent only while X's composer or a menu floats over the native cards: X's page fails to
            // start ("Something went wrong") when the web view is transparent from the beginning.
            if feed.overlay != oldValue.overlay { webView.setValue(!feed.overlay, forKey: "drawsBackground") }
            coverChanged()
        }
    }

    /// The native cards cover X's page: nothing of the page is seen until X's composer or a menu opens over them,
    /// or the page itself is shown.
    var nativeCoversPage: Bool {
        nativeCards && cardsEnabled && (feed.visible || startingUp) && !feed.overlay
    }
    private var pageCovered = false

    /// While the page is covered it keeps running (reading posts, loading more) but shows nothing: WebKit starts no
    /// media in it (X plays the videos in its view on its own, which decoded frames no one saw), and the web view is
    /// fully transparent, so what X changes in the page in the background (a video's first frame, new posts
    /// loading, images) does not have the whole window composited again.
    private func coverChanged() {
        let covered = nativeCoversPage
        guard covered != pageCovered else { return }
        pageCovered = covered
        webView.alphaValue = covered ? 0 : 1
        webView.setAllMediaPlaybackSuspended(covered)
    }

    let webView: WKWebView
    /// New notifications popping up in the window's corner.
    let notices = NoticeCenter()
    private let noticeFetcher = NotificationFetcher()
    /// X's unread notification count as last seen, nil before X's navigation has been read.
    private var unreadNotifications: Int?
    private var fetchingNotices = false
    private var noticesSeenUntil: Date? {
        get { UserDefaults.standard.object(forKey: "noticesSeenUntil") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "noticesSeenUntil") }
    }
    private let translator = PostTranslator()
    private let handler = ScriptHandler()
    private var urlObservation: NSKeyValueObservation?
    private var backObservation: NSKeyValueObservation?
    private var retriedStartup = false
    private var studioRequestUntil = Date.distantPast
    private var studioClick: (id: String, expires: Date)?
    private var popupWindows: [NSWindow] = []
    private var studioCatchers: [StudioPopupCatcher] = []

    static let home = URL(string: "https://x.com/home")!
    static let login = URL(string: "https://x.com/i/flow/login")!
    static let compose = URL(string: "https://x.com/compose/post")!

    override init() {
        sidebarVisible = UserDefaults.standard.object(forKey: "sidebarVisible") as? Bool ?? true
        nativeCards = UserDefaults.standard.object(forKey: "nativeCards") as? Bool ?? true

        let controller = WKUserContentController()
        let timelineCSS = resourceText("timeline", "css") +
            "\n@scope (.x-reader-analytics-page) {\n\(resourceText("embedded-content", "css"))}\n"
        controller.addUserScript(WKUserScript(source: bridgeScript, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true, in: readerWorld))
        // The page script leaves posts already in this language untranslated, and shows its texts in the UI language.
        controller.addUserScript(WKUserScript(
            source: "globalThis.readerTranslationTarget = \(jsStringLiteral(translator.target.tag));"
                + "globalThis.readerUILanguage = \(jsStringLiteral(UILanguage.code));",
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: readerWorld))
        controller.addUserScript(WKUserScript(source: resourceText("x-layout", "js"), injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true, in: readerWorld))
        controller.addUserScript(WKUserScript(source: resourceText("timeline", "js"), injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true, in: readerWorld))
        controller.addUserScript(WKUserScript(source: styleScript(timelineCSS, id: "x-reader-style"), injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: readerWorld))
        controller.addUserScript(WKUserScript(source: videoScript, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true, in: .page))
        controller.add(handler, contentWorld: readerWorld, name: "reader")
        controller.addScriptMessageHandler(handler, contentWorld: readerWorld, name: "readerInvoke")

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController = controller
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = safariUserAgent
        webView.allowsBackForwardNavigationGestures = true
        webView.isInspectable = true
        super.init()

        handler.model = self
        translator.requestDownload = { [weak self] configuration in
            self?.translationDownload = configuration
            self?.status = L("翻译需要先下载系统语言包，请在弹出的窗口中确认", "Translation needs a system language pack first; confirm in the window that opened")
        }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        urlObservation = webView.observe(\.url) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateNavigation() }
        }
        backObservation = webView.observe(\.canGoBack) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateNavigation() }
        }
        webView.load(URLRequest(url: Self.home))
        // The app opens on the workbench, over the home page loading behind it. Asked for as well, so it comes back
        // if X passes through another address on its way to the home page.
        nativeTab = .workbench
        workbenchRequested = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            self?.startingUp = false
        }
        warmReplyPage()
        #if DEBUG_PROBE
        DebugProbe.start(feed: webView)
        DebugProbe.replyPage = { [weak self] in self?.replyPage.webView }
        DebugProbe.postPage = { [weak self] in self?.postPage.webView }
        DebugProbe.openTab = { [weak self] id in
            guard let self, let own = self.ownHandle else { return }
            self.nativeTab = nil
            self.send("reader:nav-select", [["/" + own]])
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                self.selectTopic(id)
            }
        }
        DebugProbe.replyTo = { [weak self] path in self?.reply(to: path) }
        DebugProbe.openPost = { [weak self] path in
            if let path { self?.openPost(path) } else { self?.post = nil }
        }
        DebugProbe.showNotices = { [weak self] count, replies in
            Task { @MainActor in
                guard let self else { return }
                let fetched = await self.noticeFetcher.fetch().filter { !replies || $0.canReply }
                self.notices.enqueue(Array(fetched.prefix(count).reversed()))
            }
        }
        #endif
    }

    // MARK: Shell actions

    func go(_ destination: Destination) {
        retriedStartup = false
        if destination == .profile {
            if isXURL(webView.url) { send("reader:native-nav") }
            return
        }
        guard let url = destination.url else { return }
        // Within X's page, through its own link (see reader:nav-select); a page is loaded only where X is not open.
        if isXURL(webView.url) { send("reader:nav-select", [destination.paths]) } else { webView.load(URLRequest(url: url)) }
    }

    func signIn() {
        retriedStartup = false
        webView.load(URLRequest(url: Self.login))
    }

    func compose() {
        if isXURL(webView.url) { send("reader:compose") } else { webView.load(URLRequest(url: Self.compose)) }
    }

    func reload() {
        retriedStartup = false
        status = L("正在重新加载 X 网页和脚本…", "Reloading the X website and scripts…")
        webView.reloadFromOrigin()
    }

    func toggleLayout() {
        guard isXURL(webView.url) else { return }
        cardsEnabled.toggle()
        send("reader:toggle-layout")
    }

    func selectTopic(_ id: String) {
        guard isXURL(webView.url) else { return }
        if let tab = NativeTab(rawValue: id) {
            nativeTab = tab
            return
        }
        nativeTab = nil
        if Self.isStudio(id) { studioClick = (id, Date().addingTimeInterval(1.5)) }
        send("reader:topic-select", [id])
    }

    /// The home timeline's own tabs (For you, Following, pinned lists), as X's page shows them, while on the home
    /// page: what the workbench's timeline queue fills from.
    var timelineSources: [Topic] {
        guard currentPath == "/home" else { return [] }
        return topics.filter { NativeTab(rawValue: $0.id) == nil && !Self.isStudio($0.id) }
    }

    /// A topic of X's Creator Studio, which is clicked on X's page as a person would.
    private static func isStudio(_ id: String) -> Bool { id.hasPrefix("studio:") }

    /// Switches the home timeline to another of its tabs, staying on the workbench: the posts already queued stay,
    /// and the new tab's posts join the queue behind them.
    func selectTimelineSource(_ id: String) {
        guard isXURL(webView.url), currentPath == "/home" else { return }
        send("reader:topic-select", [id])
    }

    /// Opens the home page's workbench from the sidebar: at once on the home page, else once X has gone there.
    func openWorkbench() {
        guard isXURL(webView.url) else { return }
        if currentPath == "/home" {
            nativeTab = .workbench
        } else {
            workbenchRequested = true
            go(.home)
        }
    }

    /// Opens a sidebar item, within X's page through its own link (see `go`).
    func open(_ item: NavItem) {
        workbenchRequested = false
        nativeTab = nil
        if item.profile { return go(.profile) }
        if let destination = Destination.allCases.first(where: { $0.paths.contains(item.path) }) { return go(destination) }
        guard isXURL(webView.url) else { return }
        retriedStartup = false
        send("reader:nav-select", [[item.path]])
    }

    func selectMore(_ label: String) {
        guard isXURL(webView.url) else { return }
        send("reader:more-select", [label])
    }

    /// The language pack prompt closed; posts that waited for it are translated again.
    func translationDownloadFinished(installed: Bool) async {
        guard let configuration = translationDownload else { return }
        translationDownload = nil
        await translator.downloadFinished(configuration, installed: installed)
        status = installed ? "" : L("未下载系统语言包，改用 Google 翻译", "Language pack not downloaded; using Google Translate")
        send("reader:translation-ready")
    }

    // MARK: Native cards

    /// A post's path on X, such as /name/status/123.
    private static func isPostPath(_ path: String) -> Bool {
        path.range(of: #"^/[A-Za-z0-9_]+/status/\d+$"#, options: .regularExpression) != nil
    }

    /// Opens an X page in the post sheet, unless the sheet is open already; a post in the page kept for posts.
    private func openInSheet(_ path: String, id: String? = nil) {
        guard post == nil, let url = URL(string: path, relativeTo: Self.home)?.absoluteURL else { return }
        post = PostRequest(id: id ?? path, url: url, page: Self.isPostPath(path) ? .post : .fresh, media: media(of: path))
    }

    /// The pictures of a post the app has (on the workbench or in the timeline): its photos, a video's still.
    private func media(of path: String) -> [String] {
        let workbenchPosts = (workbench.cards.map(\.post) + workbench.queue).flatMap { [$0] + $0.following }
        let found = workbenchPosts.first { $0.id == path }?.feed
            ?? feed.posts.lazy.flatMap(\.members).first { $0.path == path }
        guard let found else { return [] }
        return found.photos.map(\.url) + (found.video.map { [$0.url] } ?? [])
    }

    func openPost(_ path: String) {
        if Self.isPostPath(path) { openInSheet(path) }
    }

    private var shownPosts = Set<String>()
    private var archive = FeedArchive()
    /// Cards the page sent that are not shown yet: changes to cards already shown wait here while the feed scrolls
    /// (a change lays the feed out again, which would hold up the scrolling), one entry per card.
    private var pendingCards: [FeedCard] = []
    private var lastSeq = 0
    private var lastScroll = Date.distantPast
    private var pendingFlush: Task<Void, Never>?
    /// The native feed scrolled in the last moment.
    var scrolling: Bool { Date().timeIntervalSince(lastScroll) < 0.3 }

    /// Called on every frame of scrolling the native feed; only notes the time.
    func noteScroll() {
        lastScroll = Date()
    }
    private var shownReport: Task<Void, Never>?

    /// Keeps cards for later, the latest version of each, and shows them once scrolling has stopped.
    private func queue(_ cards: [FeedCard]) {
        for card in cards {
            if let index = pendingCards.firstIndex(where: { $0.id == card.id }) {
                pendingCards[index] = card
            } else {
                pendingCards.append(card)
            }
        }
        guard pendingFlush == nil else { return }
        pendingFlush = Task { [weak self] in
            while let self, self.scrolling {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let self else { return }
            self.pendingFlush = nil
            guard !self.pendingCards.isEmpty, self.feed.visible else { return }
            var feed = self.feed
            feed.posts = self.archive.merge(self.pendingCards, session: self.archive.session)
            self.pendingCards = []
            if feed != self.feed { self.feed = feed }
        }
    }

    /// Notes the posts of a card that came into view or left it. Once scrolling settles, the page moves X's
    /// hidden timeline to them, so their buttons work at once instead of waiting for X to render them again.
    func cardShown(_ paths: [String], _ shown: Bool) {
        if shown { shownPosts.formUnion(paths) } else { shownPosts.subtract(paths) }
        shownReport?.cancel()
        shownReport = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.send("reader:native-visible", [Array(self.shownPosts)])
        }
    }

    /// Runs a native card's button on its hidden web card. X's composer and menus then appear over the native
    /// cards (the page turns transparent); a menu is placed next to `frame`, in the web view's coordinates.
    func cardAction(_ path: String, _ action: String, frame: CGRect? = nil) {
        // X opens a post's analytics over its whole page, which would take the place of the timeline; the post
        // sheet shows them instead, like a post opened from a card.
        if action == "analytics" {
            if Self.isPostPath(path) { openInSheet(path + "/analytics") }
            return
        }
        var args: [Any] = [path, action]
        if let frame {
            args += [Double(frame.minX), Double(frame.minY), Double(frame.width), Double(frame.height)]
        }
        send("reader:native-action", args)
    }

    /// Opens X's reply composer for a card's post, in the reply page's sheet.
    func reply(to path: String) {
        guard post == nil, let url = Self.replyURL(path) else { return }
        post = PostRequest(id: path + "/reply", url: url, page: .reply, media: media(of: path))
    }

    /// The pointer is on a card's reply button: the reply page gets that reply ready out of sight.
    func prepareReply(to path: String) {
        guard post == nil, let url = Self.replyURL(path) else { return }
        replyPage.prepareReply(url)
    }

    private static func replyURL(_ path: String) -> URL? {
        guard isPostPath(path), let id = path.split(separator: "/").last else { return nil }
        return URL(string: "https://x.com/intent/post?in_reply_to=\(id)")
    }

    /// A post was answered (in the reply sheet, or with X's Reply on a post's page): the notifications about it
    /// leave the workbench's queue, dealt with.
    private func answered(_ id: String?) {
        guard let id else { return }
        workbench.noteReplied(to: id)
        for notice in workbench.notices where notice.link?.hasSuffix("/status/" + id) == true {
            workbench.discardNotice(notice.id)
        }
    }

    /// X made the reply: its sheet closes.
    private func replySent() {
        guard post?.reply == true else { return }
        post = nil
        flashStatus(L("回复已发出", "Reply sent"))
    }

    /// Starts X in the pages kept for posts and replies, out of sight, so the first post or reply does not wait.
    private func warmReplyPage() {
        Task {
            try? await Task.sleep(for: .seconds(8))
            if post?.reply != true, replyPage.webView.url == nil { replyPage.reset() }
            try? await Task.sleep(for: .seconds(2))
            if post?.page != .post, postPage.webView.url == nil { postPage.reset() }
        }
    }

    private var statusFlash: Task<Void, Never>?

    /// A status that goes away after a few seconds, unless another took its place.
    private func flashStatus(_ text: String) {
        status = text
        statusFlash?.cancel()
        statusFlash = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, status == text else { return }
            status = ""
        }
    }

    /// A control on the profile card, passed on to X's own (see reader:profile-action in timeline.js).
    func profileAction(_ action: String) {
        send("reader:profile-action", [action])
    }

    /// A link in a native card: posts and other X pages open in the sheet, the rest in the default browser.
    func open(_ url: URL) {
        guard ["http", "https"].contains(url.scheme) else { return }
        if isXURL(url) {
            guard post == nil else { return }
            post = PostRequest(id: url.absoluteString, url: url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    private var nearBottom: Bool?
    private var nearBottomSent = Date.distantPast
    /// Tells the page whether the cards are near their end, so it loads more. Being near the end is also sent again
    /// (at most every 1.5 s) when the cards grow or a load ends while the end is still in view: otherwise the page
    /// would stop once a page of posts was not enough to move the end out of view.
    /// The workbench's desk and queue, filled from the home timeline.
    let workbench = WorkbenchBoard()

    /// The workbench asks for more of the home timeline while its queue runs low (and stops asking when it has
    /// enough, or closes): X's hidden page loads more at its reader's pace, as for the native feed's end.
    func workbenchNeedsMore(_ more: Bool) {
        guard !more || (workbenchShown && currentPath == "/home") else { return }
        nativeScrolled(nearBottom: more, workbench: true)
    }

    /// The native feed's end is near (or not), or the workbench's queue runs low: X's page loads more, or stops. While
    /// the workbench is open only it asks: the feed under it, out of sight, would call off what it asked for whenever
    /// new cards made the feed taller.
    func nativeScrolled(nearBottom: Bool, workbench: Bool = false) {
        if workbenchShown, !workbench { return }
        let repeated = nearBottom && nearBottom == self.nearBottom
        if repeated, Date().timeIntervalSince(nearBottomSent) < 1.5 { return }
        if !repeated, nearBottom == self.nearBottom { return }
        self.nearBottom = nearBottom
        nearBottomSent = Date()
        send("reader:native-scroll", [nearBottom])
    }

    func postFailed() {
        post = nil
        status = L("原帖加载失败，可以再点一次卡片", "The post failed to load; click the card to try again")
    }

    // MARK: Appearance

    private var themeSwitch = 0

    /// Switches the app's appearance. A change of appearance makes X re-render its whole page, which keeps the page
    /// from painting for a few seconds, so the web view keeps its old appearance until the reader has painted its
    /// cards in the new theme; X follows afterwards.
    func applyTheme(_ theme: Theme) {
        themeSwitch += 1
        let current = themeSwitch
        webView.appearance = webView.effectiveAppearance
        NSApp.appearance = theme.appearance
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        webView.callAsyncJavaScript("await globalThis.readerApplyTheme?.(theme)",
                                    arguments: ["theme": dark ? "dark" : "light"], in: nil, in: readerWorld) { [weak self] _ in
            self?.releaseWebAppearance(after: current)
        }
        // A hidden page may never paint, and a page without the reader never answers.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.releaseWebAppearance(after: current)
        }
    }

    private func releaseWebAppearance(after themeSwitch: Int) {
        guard self.themeSwitch == themeSwitch else { return }
        webView.appearance = nil
    }

    // MARK: Page bridge

    private func send(_ channel: String, _ args: [Any] = []) {
        webView.callAsyncJavaScript("globalThis.readerBridge?.__emit(channel, args)",
                                 arguments: ["channel": channel, "args": args], in: nil, in: readerWorld)
    }

    private func fromFeed(_ message: WKScriptMessage) -> Bool {
        message.webView === webView && message.frameInfo.isMainFrame && isXURL(webView.url)
    }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard fromFeed(message), let body = message.body as? [String: Any],
              let channel = body["channel"] as? String else { return }
        let args = body["args"] as? [Any] ?? []

        switch channel {
        case "reader:relations":
            guard let json = args.first as? String, let path = args.dropFirst().first as? String,
                  let own = ownHandle else { return }
            relations.record(json: json, path: path, own: own)
        case "reader:ties":
            // As X said it with the posts it sent: ahead of the relations record, which may have missed some.
            guard let json = args.first as? String,
                  let found = try? JSONDecoder().decode([String: [String: Bool]].self, from: Data(json.utf8)) else { return }
            workbench.learn(ties: found.mapValues {
                RelationStore.Tie(followsMe: $0["followedBy"] ?? false, iFollow: $0["following"] ?? false)
            })
        case "reader:replies":
            guard let json = args.first as? String, let own = ownHandle else { return }
            replyLog.learn(json, owner: own)
        case "reader:topics":
            guard let items = args.first as? [[String: Any]], items.count <= 80 else { return }
            topics = items.compactMap { item in
                guard let id = item["id"] as? String, id.count <= 1024,
                      let label = item["label"] as? String, label.count <= 120 else { return nil }
                return Topic(id: id, label: label, selected: (item["selected"] as? Bool) ?? false,
                             group: item["group"] as? String, description: item["description"] as? String)
            }
        case "reader:more-items":
            guard let labels = args.first as? [String], labels.count <= 40 else { return }
            moreItems = labels.filter { $0.count <= 160 }
        case "reader:nav-items":
            guard let items = args.first as? [[String: Any]], items.count <= 30 else { return }
            var read = items.compactMap { item -> NavItem? in
                guard let label = item["label"] as? String, let path = item["path"] as? String,
                      path.hasPrefix("/"), label.count <= 60, path.count <= 200 else { return nil }
                return NavItem(label: label, path: path, badge: (item["badge"] as? String) ?? "",
                               profile: (item["profile"] as? Bool) ?? false)
            }
            // X shows its "who to follow" in its navigation only at times: the sidebar always has it, after the
            // notifications, opening the people to follow as cards.
            if !read.isEmpty, !read.contains(where: { $0.path == NavItem.whoToFollow.path }) {
                let after = read.firstIndex { $0.path == "/notifications" }
                    ?? read.firstIndex { $0.path == "/explore" } ?? 0
                read.insert(NavItem.whoToFollow, at: min(after + 1, read.count))
            }
            navItems = read
            notificationCountChanged()
        case "reader:nav-load":
            guard let path = args.first as? String, path.hasPrefix("/"), !path.hasPrefix("//"),
                  let url = URL(string: path, relativeTo: Self.home)?.absoluteURL, isXURL(url) else { return }
            webView.load(URLRequest(url: url))
        case "reader:diagnostic":
            // The page found no posts to copy where X's page shows some (see timeline.js, reportMissedPosts).
            NSLog("XPostGrid: %@", String((args.first as? String ?? "").prefix(2000)))
        case "reader:segment-loop":
            NSLog("XPostGrid: held a video segment X asked for over and over: %@", args.first as? String ?? "")
        case "reader:native-nav-unavailable":
            status = L("此入口需要先登录 X，或在原网页中打开", "Sign in to X first, or open this on the X website")
        case "reader:startup-stall":
            if retriedStartup {
                status = L("X 仍停在启动画面，可以点「刷新」重试", "X is still on its start screen; click Refresh to try again")
            } else {
                retriedStartup = true
                status = L("X 网页启动超时，正在重新加载…", "X took too long to start; reloading…")
                webView.reloadFromOrigin()
            }
        case "reader:reply":
            // A web card's reply button.
            if let path = args.first as? String { reply(to: path) }
        case "reader:open-post":
            if let path = args.first as? String { openPost(path) }
        case "reader:open-link":
            // A website on a web profile card.
            guard let link = args.first as? String, link.count <= 2000, let url = URL(string: link),
                  url.scheme == "https" else { return }
            open(url)
        case "reader:open-article":
            // One's own article, in X's read-only preview.
            guard let path = args.first as? String,
                  path.range(of: #"^/compose/articles/edit/\d+/preview$"#, options: .regularExpression) != nil else { return }
            openInSheet(path)
        case "reader:posts":
            guard let json = args.first as? String, json.utf8.count <= 20_000_000,
                  var feed = try? JSONDecoder().decode(Feed.self, from: Data(json.utf8)) else { return }
            let newSession = feed.session != archive.session
            if newSession {
                pendingCards = []
            } else if feed.seq != lastSeq + 1 {
                // A message went missing: the page sends all its cards again (this one is still taken in).
                send("reader:native-resync")
            }
            lastSeq = feed.seq
            feed.seq = 0
            let incoming = feed.posts
            // Not visible (e.g. notifications): nothing is shown, but the kept posts stay for coming back.
            if feed.visible {
                // New cards (more posts at the end) are shown at once; changes to cards already shown wait while
                // the feed scrolls, and are shown together once it stops.
                if newSession || !scrolling || incoming.contains(where: { !archive.holds($0) }) {
                    feed.posts = archive.merge(pendingCards + incoming, session: feed.session)
                    pendingCards = []
                } else {
                    queue(incoming)
                    feed.posts = archive.merge([], session: feed.session)
                }
            }
            let loadEnded = !self.feed.status.isEmpty && feed.status.isEmpty
            // Nothing that is shown changed (e.g. only cards that were the same again): the feed is left alone.
            if feed != self.feed { self.feed = feed }
            // The workbench's queue fills from the home timeline.
            if feed.visible, currentPath == "/home" {
                workbench.receive(feed.posts)
                // The account is known by now: its ties, if not read yet (the workbench may have opened first).
                if workbench.ties.isEmpty { refreshWorkbenchTies() }
            }
            if loadEnded, nearBottom == true {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(1.5))
                    guard let self, self.nearBottom == true else { return }
                    self.nativeScrolled(nearBottom: true, workbench: self.workbenchShown)
                }
            }
        case "reader:open-notification":
            guard webView.url?.path.hasPrefix("/notifications") == true, let destination = args.first as? String,
                  destination.count <= 2000, let url = URL(string: destination, relativeTo: Self.home)?.absoluteURL,
                  url.host == "x.com", url.user == nil, url.password == nil else { return }
            webView.load(URLRequest(url: url))
        case "reader:studio-target":
            guard args.count == 3, let id = args[0] as? String, let x = args[1] as? Int, let y = args[2] as? Int,
                  let click = studioClick, click.id == id, click.expires > Date() else { return }
            studioClick = nil
            clickFeed(at: CGPoint(x: x, y: y))
        default:
            break
        }
    }

    fileprivate func invoke(_ message: WKScriptMessage) async -> (Any?, String?) {
        guard fromFeed(message), let body = message.body as? [String: Any],
              let channel = body["channel"] as? String else { return ("", nil) }
        let args = body["args"] as? [Any] ?? []

        switch channel {
        case "reader:translate":
            guard let text = args.first as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.count <= 5000 else { return ("", nil) }
            // A text X gives no language for (a bio) is told by the system's language recognition, or left as is.
            let given = (args.count > 1 ? args[1] as? String : nil).flatMap { $0.isEmpty ? nil : $0 }
            guard let language = given ?? PostTranslator.recognizedLanguage(of: text) else { return ("", nil) }
            do {
                switch try await translator.translate(text, language: language) {
                case .translated(let translation, let provider):
                    return (["text": translation, "provider": provider, "language": language], nil)
                case .none:
                    return ("", nil)
                case .waitingForDownload:
                    // Shown untranslated for now; "reader:translation-ready" retries it without a back-off.
                    return ("", nil)
                }
            } catch {
                #if DEBUG_PROBE
                print("TRANSLATE-ERROR", language, error)
                fflush(stdout)
                #endif
                return (nil, "translation failed: \(error)")
            }
        case "reader:native-mode":
            return (nativeCards, nil)
        case "reader:open-studio":
            if let href = args.first as? String, href.count <= 2000, let url = URL(string: href),
               isXURL(url), url.path.hasPrefix("/i/") {
                webView.load(URLRequest(url: url))
                return (true, nil)
            }
            studioRequestUntil = Date().addingTimeInterval(4)
            return (false, nil)
        default:
            return (nil, "unknown channel")
        }
    }

    /// X only opens some creator studio tools for a trusted click, so send a real one to the web view.
    private func clickFeed(at point: CGPoint) {
        guard let window = webView.window, point.x >= 0, point.y >= 0,
              point.x < webView.bounds.width, point.y < webView.bounds.height else { return }
        let local = NSPoint(x: point.x, y: webView.isFlipped ? point.y : webView.bounds.height - point.y)
        let location = webView.convert(local, to: nil)
        window.makeFirstResponder(webView)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil,
                                              eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) {
                window.sendEvent(event)
            }
        }
    }

    // MARK: Notifications

    /// When X's unread notification count goes up (X asks for it about every 30 seconds, and at launch), the newest
    /// notifications are read and the new ones pop up. Not while X's notifications are on screen: they are there.
    private func notificationCountChanged() {
        guard let item = navItems.first(where: { $0.path == "/notifications" }) else { return }
        let count = Int(item.badge.filter(\.isNumber)) ?? 0
        let previous = unreadNotifications ?? 0
        unreadNotifications = count
        guard count > previous, currentPath?.hasPrefix("/notifications") != true else { return }
        Task { await showNewNotifications(upTo: count) }
    }

    private func showNewNotifications(upTo count: Int) async {
        guard !fetchingNotices else { return }
        fetchingNotices = true
        let fetched = await noticeFetcher.fetch()
        fetchingNotices = false
        guard let newest = fetched.compactMap(\.time).max(), currentPath?.hasPrefix("/notifications") != true else { return }
        // The unread ones are the newest few on X's list; of those, the ones newer than any shown before.
        let seenUntil = noticesSeenUntil
        let fresh = fetched.prefix(min(count, 5)).filter { notice in
            guard let time = notice.time else { return false }
            return seenUntil.map { time > $0 } ?? true
        }
        noticesSeenUntil = max(newest, seenUntil ?? newest)
        // On the workbench its notification queue has them: no pop-up over it.
        if !workbenchShown { notices.enqueue(fresh.reversed()) }
        workbench.receive(notices: fetched)
        // The count may have gone up again while X's page was read.
        if let unread = unreadNotifications, unread > count { await showNewNotifications(upTo: unread) }
    }

    /// A notification's card opens what it is about: a post in the detail window (in the page kept for posts, where
    /// it can be liked, replied to and so on as on X), a profile there too, X's grouped notifications (more people
    /// liked a post) on X's own list. The card stays while another detail window is open.
    func openNotice(_ notice: XNotice) {
        if let link = notice.target, let url = URL(string: link, relativeTo: Self.home)?.absoluteURL, isXURL(url) {
            guard post == nil else { return }
            notices.dismiss()
            openInSheet(link)
        } else {
            notices.dismiss()
            send("reader:nav-select", [["/notifications"]])
        }
    }

    /// Reads X's newest notifications into the workbench's notification queue as it opens. New ones come as X's
    /// unread count goes up (see showNewNotifications); X's notifications page, loaded out of sight for each read,
    /// is read again only every five minutes besides, in case X's count missed one.
    func workbenchNotices() async {
        while !Task.isCancelled, workbenchShown {
            if !fetchingNotices {
                fetchingNotices = true
                let fetched = await noticeFetcher.fetch()
                fetchingNotices = false
                workbench.receive(notices: fetched)
            }
            try? await Task.sleep(for: .seconds(300))
        }
    }

    /// Reads how the workbench's authors stand with the account from the relations record (again as it changes).
    func refreshWorkbenchTies() {
        guard let own = ownHandle else { return }
        workbench.ownHandle = own
        let ties = relations.ties(handle: own)
        if ties != workbench.ties { workbench.ties = ties }
    }

    /// A notification taken from the workbench's queue opens what it is about, as its card does when it pops up. It
    /// stays in the queue, marked read, while its sheet is open, and leaves it when the sheet closes; one X shows only
    /// on its own list leaves at once.
    func openWorkbenchNotice(_ notice: XNotice) {
        if let link = notice.target, let url = URL(string: link, relativeTo: Self.home)?.absoluteURL, isXURL(url) {
            guard post == nil else { return }
            workbench.markOpened(notice.id)
            openInSheet(link)
            if post != nil { openedNotice = notice.id }
        } else {
            // X's list, in a sheet: X's page under the workbench stays on the home timeline, which fills its queue.
            workbench.discardNotice(notice.id)
            openInSheet("/notifications")
        }
    }

    /// A reply or mention's Reply: X's composer for it, in the reply sheet.
    func replyToNotice(_ notice: XNotice) {
        guard post == nil, let link = notice.link, notice.canReply else { return }
        notices.dismiss()
        reply(to: link)
    }

    /// Goes back to the page this one was opened from (see canGoBack): from an article's editor, past X's editor
    /// and its focus mode, which X keeps as pages of their own, to the page before them all (the list of articles).
    func goBack() {
        guard canGoBack else { return }
        if fromStudio {
            if let studio = webView.backForwardList.backList.last(where: { Self.isStudioHome($0.url.path) }) {
                webView.go(to: studio)
            } else {
                webView.load(URLRequest(url: URL(string: "https://x.com/i/jf/creators/studio")!))
            }
        } else if let path = webView.url?.path, Self.isArticleEditor(path),
           let item = webView.backForwardList.backList.last(where: { !Self.isArticleEditor($0.url.path) }) {
            webView.go(to: item)
        } else {
            webView.goBack()
        }
    }

    /// Opens a person's profile from the relations tab, within X's page.
    func openProfile(_ handle: String) {
        guard handle.range(of: #"^[A-Za-z0-9_]{1,15}$"#, options: .regularExpression) != nil else { return }
        nativeTab = nil
        send("reader:nav-select", [["/" + handle]])
    }

    /// Opens one of the account's own lists (followers, verified_followers, following, or its replies) to record
    /// more of it.
    func openOwnList(_ list: String) {
        guard let own = ownHandle, ["followers", "verified_followers", "following", "with_replies"].contains(list) else { return }
        nativeTab = nil
        send("reader:nav-select", [["/\(own)/\(list)"]])
    }

    /// The signed-in account's profile, on any of its tabs.
    private func isOwnProfile(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map { $0.lowercased() }
        guard let own = ownHandle?.lowercased(), parts.first == own, parts.count <= 2 else { return false }
        return parts.count == 1 || ["with_replies", "reposts", "articles", "highlights", "superfollows", "media", "likes"]
            .contains(parts[1])
    }

    /// A path of the signed-in account's (its profile, or one of its posts).
    private func isOwn(_ path: String) -> Bool {
        guard let own = navItems.first(where: \.profile)?.path.split(separator: "/").first?.lowercased() else { return false }
        return path.split(separator: "/").first?.lowercased() == own
    }

    /// X published an article and went from its editor to the post it made for it, in X's own wide page. The window
    /// goes back to the list of articles (the next one to publish), and the article as published opens over it in
    /// the detail window, where it can be read, liked, shared and so on.
    private func articlePublished(_ path: String) {
        if let list = webView.backForwardList.backList.last(where: { Self.isArticlesList($0.url.path) }) {
            webView.go(to: list)
        } else {
            webView.load(URLRequest(url: URL(string: "https://x.com/compose/articles")!))
        }
        openInSheet(path)
    }

    private static func isArticlesList(_ path: String) -> Bool {
        path.range(of: #"^/compose/articles/?$"#, options: .regularExpression) != nil
    }

    /// X's editor for an article, or its focus mode.
    private static func isArticleEditor(_ path: String) -> Bool {
        path.range(of: #"^/compose/articles/edit/\d+(/focus)?/?$"#, options: .regularExpression) != nil
    }

    /// X's pages that are not profiles (as timeline.js has them).
    private static let xPages: Set<String> = ["home", "explore", "notifications", "messages", "search", "settings", "i",
        "compose", "login", "logout", "signup", "tos", "privacy", "jobs", "hashtag", "intent", "share", "account",
        "bookmarks", "lists", "communities", "premium", "jf", "grok", "chat"]

    /// Someone else's profile, on any of its tabs (posts, replies, reposts, articles, media…); the signed-in
    /// account's own, the sidebar's, is not.
    private func isOthersProfile(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map { $0.lowercased() }
        guard let handle = parts.first, parts.count <= 2, !Self.xPages.contains(handle),
              handle.range(of: #"^[a-z0-9_]{1,15}$"#, options: .regularExpression) != nil else { return false }
        if parts.count == 2, !["with_replies", "reposts", "articles", "highlights", "superfollows", "media", "likes"]
            .contains(parts[1]) { return false }
        let own = navItems.first(where: \.profile)?.path.split(separator: "/").first?.lowercased()
        return handle != own
    }

    private func updateNavigation() {
        if startingUp, let url = webView.url, url.path != "/home", url.absoluteString != "about:blank" {
            startingUp = false
        }
        guard isXURL(webView.url), let path = webView.url?.path else {
            active = nil
            currentPath = nil
            canGoBack = false
            return
        }
        let previous = currentPath
        currentPath = path
        if let tab = nativeTab, !nativeTabs(for: path).contains(tab) { nativeTab = nil }
        if workbenchRequested, path == "/home" {
            workbenchRequested = false
            nativeTab = .workbench
        }
        if Self.isStudioHome(path) || navItems.contains(where: { $0.path == path })
            || Destination.allCases.contains(where: { $0.url?.path == path }) {
            fromStudio = false
        } else if let previous, Self.isStudioHome(previous) {
            fromStudio = true
        }
        canGoBack = fromStudio
            || webView.canGoBack && (isOthersProfile(path) || Self.isArticleEditor(path))
        if let previous, Self.isArticleEditor(previous), Self.isPostPath(path), isOwn(path) {
            articlePublished(path)
        }
        if path.hasPrefix("/notifications") {
            notices.clear()
            active = .notifications
        } else if path == "/i/chat" || path.hasPrefix("/messages") {
            active = .messages
        } else {
            active = Destination.allCases.first { $0.url?.path == path }
        }
    }

    fileprivate func studioPopupCaught(_ catcher: StudioPopupCatcher, url: URL) {
        studioCatchers.removeAll { $0 === catcher }
        studioRequestUntil = .distantPast
        webView.load(URLRequest(url: url))
    }

    /// The creator studio's own page, with its list of tools.
    private static func isStudioHome(_ path: String) -> Bool {
        path.range(of: #"^/i/jf/creators/studio/?$"#, options: .regularExpression) != nil
    }

    private static func isStudioPath(_ url: URL) -> Bool {
        url.path.range(of: #"/(creator[-_]?studio|creator_hub|creators/studio)(/|$)"#,
                       options: [.regularExpression, .caseInsensitive]) != nil
    }
}

extension ReaderModel: WKNavigationDelegate, WKUIDelegate {
    /// X's buttons for adding pictures and videos (to an article, a post or a reply).
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void) {
        FilePicker.choose(parameters, for: webView, completion: completionHandler)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        topics = []
        updateNavigation()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        status = ""
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        status = L("X 网页加载失败", "X failed to load") + " · \(error.localizedDescription)"
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // The page (e.g. closed by the system for its memory) starts over: its cards and their buttons are gone,
        // so the native cards wait for the new ones instead of offering posts that can no longer be acted on.
        feed = Feed(status: L("X 网页已重新启动，正在重新加载…", "X's page restarted; reloading…"))
        archive = FeedArchive()
        pendingCards = []
        shownPosts.removeAll()
        webView.reload()
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let url = navigationAction.request.url
        let studioRequested = Date() < studioRequestUntil

        // Creator studio tools open as popups; show them in the main view instead.
        if let url, isXURL(url), studioRequested || Self.isStudioPath(url) {
            studioRequestUntil = .distantPast
            webView.load(URLRequest(url: url))
            return nil
        }
        if studioRequested, url == nil || url?.absoluteString == "about:blank" || url?.absoluteString == "" {
            let catcher = StudioPopupCatcher(model: self, configuration: configuration)
            studioCatchers.append(catcher)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak catcher] in
                self?.studioCatchers.removeAll { $0 === catcher }
            }
            return catcher.webView
        }
        // Ordinary links to other sites open in the default browser.
        if navigationAction.navigationType == .linkActivated, let url, !isXURL(url),
           ["http", "https"].contains(url.scheme) {
            NSWorkspace.shared.open(url)
            return nil
        }
        guard url == nil || url?.scheme == "https" || url?.absoluteString == "about:blank" else { return nil }

        // Sign-in flows (Google, Apple) need a real popup that shares the opener's session.
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popup.customUserAgent = safariUserAgent
        popup.uiDelegate = self
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 680),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = L("X 网页窗口", "X Window")
        window.contentView = popup
        window.center()
        window.makeKeyAndOrderFront(nil)
        popupWindows = popupWindows.filter(\.isVisible) + [window]
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        for window in popupWindows where window.contentView === webView { window.close() }
        popupWindows = popupWindows.filter(\.isVisible)
    }
}

/// Receives the about:blank popup X opens for a studio tool and forwards its first real URL to the webView.
@MainActor
final class StudioPopupCatcher: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private weak var model: ReaderModel?

    init(model: ReaderModel, configuration: WKWebViewConfiguration) {
        self.model = model
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, isXURL(url) else {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        model?.studioPopupCaught(self, url: url)
    }
}

/// WebKit retains its message handlers, so this forwards to the model without keeping it alive.
final class ScriptHandler: NSObject, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    weak var model: ReaderModel?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { model?.receive(message) }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        MainActor.assumeIsolated {
            guard let model else {
                replyHandler(nil, "closed")
                return
            }
            Task { @MainActor in
                let (value, error) = await model.invoke(message)
                replyHandler(value, error)
            }
        }
    }
}
