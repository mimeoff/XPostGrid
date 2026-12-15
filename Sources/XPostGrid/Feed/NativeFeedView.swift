import AppKit
import SwiftUI

/// The timeline as native cards, laid out in columns of 340–560pt like the web cards.
///
/// The cards scroll in an AppKit collection view, each card a SwiftUI view in a cell that is reused. Scrolling then
/// only moves the cards' layers: SwiftUI lays out and draws a card when it comes into view or its content changes.
/// With all the cards in one SwiftUI scroll view, it placed every card on screen again on every frame of scrolling.
struct NativeFeedView: View {
    @ObservedObject var model: ReaderModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let loadingFirstScreen = model.feed.posts.isEmpty && (!model.feed.status.isEmpty || model.startingUp)
        GeometryReader { geometry in
            FeedCollection(model: model, cards: model.feed.posts, profile: model.feed.profile,
                           timeline: model.feed.timeline, topInset: geometry.safeAreaInsets.top,
                           reduceMotion: reduceMotion)
                // The cards scroll under the toolbar (the top inset keeps the first row clear of it), but start
                // beside the sidebar: macOS 26's sidebar floats over the detail column, and the leading safe area
                // is its width.
                .ignoresSafeArea(edges: [.top, .bottom])
        }
        // The first cards fade in as the indicator fades out.
        .opacity(loadingFirstScreen ? 0 : 1)
        .overlay {
            if loadingFirstScreen {
                // Until X's first page arrives there is nothing real to show, so no made-up cards either: one
                // small indicator in the middle of the window.
                FirstLoadIndicator(text: model.feed.status)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if !model.feed.status.isEmpty, !loadingFirstScreen {
                Text(model.feed.status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: reduceMotion ? 0.15 : 0.4), value: loadingFirstScreen)
        .animation(.easeOut(duration: 0.2), value: model.feed.status)
        .background(backdrop)
    }

    /// The page under the cards: a calm, nearly neutral gray (pale in light mode, near black in dark mode) with
    /// only a trace of colour at the top, so the cards, not the page, carry the content.
    private var backdrop: some View {
        let dark = colorScheme == .dark
        return ZStack {
            (dark ? Color(red: 0.067, green: 0.071, blue: 0.082) : Color(red: 0.941, green: 0.945, blue: 0.957))
            LinearGradient(colors: [Color.blue.opacity(dark ? 0.07 : 0.05), .clear],
                           startPoint: .top, endPoint: .center)
        }
        .ignoresSafeArea()
    }
}

/// Shown while the first posts load, where they will appear: a spinner like the one X shows over a timeline that
/// is loading, and under it what is happening when there is something to say.
private struct FirstLoadIndicator: View {
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            LoadingSpinner()
            if !text.isEmpty {
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: text)
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text.isEmpty ? L("正在加载帖子…", "Loading posts…") : text)
    }
}

/// A ring in X's blue with a quarter of it bright, turning once every 0.75s.
struct LoadingSpinner: View {
    var size: CGFloat = 30
    @State private var turning = false

    var body: some View {
        let blue = Color(red: 29 / 255, green: 155 / 255, blue: 240 / 255)
        let line = size * 0.125
        ZStack {
            Circle().stroke(blue.opacity(0.2), lineWidth: line)
            Circle()
                .trim(from: 0, to: 0.25)
                .stroke(blue, style: StrokeStyle(lineWidth: line, lineCap: .round))
                // Only the turn repeats: an animation on the whole spinner also took up whatever moved it in the
                // same moment (a sheet sizing itself as it opens), and sent it back and forth for good.
                .animation(.linear(duration: 0.75).repeatForever(autoreverses: false)) { content in
                    content.rotationEffect(.degrees(turning ? 270 : -90))
                }
        }
        .frame(width: size, height: size)
        .onAppear { turning = true }
    }
}

/// Column sizes for the window's width: one full-width column on a narrow window, more columns of 340–560pt as it
/// widens, and on a very wide window the columns stop growing and sit in the middle.
struct FeedGrid {
    let spacing: CGFloat
    let count: Int
    let columnWidth: CGFloat
    let contentWidth: CGFloat

    init(width: CGFloat) {
        spacing = width < 720 ? 10 : 14
        let minimum: CGFloat = 340
        let maximum: CGFloat = 560
        let available = max(0, width - spacing * 2)
        let fitting = max(1, Int((available + spacing) / (minimum + spacing)))
        count = min(fitting, 6)
        let even = (available - spacing * CGFloat(count - 1)) / CGFloat(count)
        columnWidth = max(1, count == 1 ? min(available, 680) : min(even, maximum))
        contentWidth = columnWidth * CGFloat(count) + spacing * CGFloat(count - 1)
    }
}

// MARK: - The collection view

private struct FeedCollection: NSViewRepresentable {
    let model: ReaderModel
    let cards: [FeedCard]
    let profile: ProfileInfo?
    let timeline: String
    let topInset: CGFloat
    let reduceMotion: Bool

    func makeCoordinator() -> FeedCollectionController { FeedCollectionController(model: model) }

    func makeNSView(context: Context) -> NSScrollView { context.coordinator.scrollView }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.update(cards: cards, profile: profile, timeline: timeline, topInset: topInset,
                                   reduceMotion: reduceMotion)
    }

    static func dismantleNSView(_ view: NSScrollView, coordinator: FeedCollectionController) {
        coordinator.dismantle()
    }
}

/// Keeps the collection view in step with the feed, and reports scrolling to the model.
@MainActor
final class FeedCollectionController: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
    let model: ReaderModel
    let scrollView = NSScrollView()
    private let collectionView = NSCollectionView()
    private let layout = FeedColumnsLayout()
    private let measurer: CardMeasurer
    private let headerMeasurer = ProfileHeaderMeasurer()
    private var cards: [FeedCard] = []
    /// The profile whose posts these are, in a card above the columns.
    private(set) var profile: ProfileInfo?
    private var timeline: String?
    private var reduceMotion = false
    /// Where the scrolling last changed direction; the toolbar hides or comes back once it has moved far enough.
    private var turn: CGFloat = 0
    private var lastOffset: CGFloat = 0
    private var lastScroll = Date.distantPast
    /// What was last told to the model about the end of the feed: whether it is near, and the feed's height.
    private var bottomReport: (near: Bool, height: CGFloat)?
    /// Cards that arrived while the feed was showing, and when: they fade in as they first come into view.
    private var arrivals: [String: Date] = [:]
    /// The scroll position is being kept in place by the app, not moved by the user.
    private var adjusting = false
    private var measuring = false

    init(model: ReaderModel) {
        self.model = model
        measurer = CardMeasurer(model: model)
        super.init()
        layout.source = self
        collectionView.collectionViewLayout = layout
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isSelectable = false
        collectionView.backgroundColors = [.clear]
        collectionView.register(CardItem.self, forItemWithIdentifier: CardItem.identifier)
        collectionView.register(ProfileHeaderElement.self, forSupplementaryViewOfKind: ProfileHeaderElement.kind,
                                withIdentifier: ProfileHeaderElement.identifier)
        scrollView.documentView = collectionView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    func dismantle() {
        NotificationCenter.default.removeObserver(self)
        for item in collectionView.visibleItems() { release(item) }
    }

    // MARK: Updates

    func update(cards new: [FeedCard], profile: ProfileInfo?, timeline: String, topInset: CGFloat, reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        if scrollView.contentInsets.top != topInset {
            scrollView.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
        }
        let stats = Self.isReplies(timeline) ? profile.map { ReplyStats(cards: new, owner: $0.handle) } : nil
        if timeline != self.timeline {
            let switched = self.timeline != nil
            self.timeline = timeline
            self.profile = profile
            replyStats = stats
            cards = new
            arrivals = [:]
            layout.reset()
            collectionView.reloadData()
            scrollToTop()
            if switched { model.setToolbarHidden(false) }
            reportBottom()
            return
        }
        if profile != self.profile || (stats != nil) != (replyStats != nil) {
            // The cards under it move with its height, keeping what is being read in place.
            let anchor = anchorCard()
            self.profile = profile
            replyStats = stats
            layout.invalidateLayout()
            layout.compute()
            showHeader()
            keep(anchor)
        } else if stats != replyStats {
            // Only what the strip says: the card keeps its height.
            replyStats = stats
            showHeader()
        }
        guard new != cards else { return }
        let old = cards
        if old.isEmpty {
            cards = new
            collectionView.reloadData()
        } else {
            let anchor = anchorCard()
            let oldIDs = old.map(\.id)
            let newIDs = new.map(\.id)
            if oldIDs == newIDs {
                cards = new
            } else {
                let now = Date()
                arrivals = arrivals.filter { now.timeIntervalSince($0.value) < 2 }
                var removed = Set<IndexPath>()
                var inserted = Set<IndexPath>()
                for change in newIDs.difference(from: oldIDs) {
                    switch change {
                    case let .remove(offset, _, _):
                        removed.insert(IndexPath(item: offset, section: 0))
                    case let .insert(offset, id, _):
                        inserted.insert(IndexPath(item: offset, section: 0))
                        arrivals[id] = now
                    }
                }
                layout.arrange(inserted: Set(inserted.map(\.item)), in: new, seenTo: scrollView.contentView.bounds.maxY)
                collectionView.performBatchUpdates {
                    cards = new
                    if !removed.isEmpty { collectionView.deleteItems(at: removed) }
                    if !inserted.isEmpty { collectionView.insertItems(at: inserted) }
                }
            }
            // Cards kept in their cells but changed (counts, a translation) show their new content.
            for item in collectionView.visibleItems() {
                guard let item = item as? CardItem, let path = collectionView.indexPath(for: item),
                      path.item < cards.count else { continue }
                item.show(cards[path.item], model: model)
            }
            layout.invalidateLayout()
            keep(anchor)
        }
        reportBottom()
        measureLater()
    }

    private func scrollToTop() {
        adjusting = true
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: -scrollView.contentInsets.top))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        adjusting = false
        lastOffset = 0
        turn = 0
    }

    /// The first card on screen and how far below the top of the window it is, when the feed is scrolled down: a
    /// change to the cards above it (one that arrived, one that got taller) should not move what is being read.
    private func anchorCard() -> (id: String, offset: CGFloat)? {
        let visible = scrollView.contentView.bounds
        guard visible.minY + scrollView.contentInsets.top > 1 else { return nil }
        var best: (id: String, offset: CGFloat)?
        for (index, frame) in layout.frames.enumerated() where frame.maxY > visible.minY && frame.minY < visible.maxY {
            guard index < cards.count else { break }
            if best == nil || frame.minY - visible.minY < best!.offset {
                best = (cards[index].id, frame.minY - visible.minY)
            }
        }
        return best
    }

    private func keep(_ anchor: (id: String, offset: CGFloat)?) {
        guard let anchor else { return }
        layout.compute()
        guard let index = cards.firstIndex(where: { $0.id == anchor.id }), index < layout.frames.count else { return }
        let visible = scrollView.contentView.bounds
        let delta = layout.frames[index].minY - visible.minY - anchor.offset
        guard abs(delta) > 0.5 else { return }
        adjusting = true
        collectionView.layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: NSPoint(x: visible.minX, y: visible.minY + delta))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        lastOffset += delta
        turn += delta
        adjusting = false
    }

    // MARK: Measuring

    func measure(_ card: FeedCard, width: CGFloat) -> CGFloat {
        measurer.height(of: card, width: width)
    }

    /// The profile card's height at the columns' width, none without a profile.
    func headerHeight(width: CGFloat) -> CGFloat {
        guard let profile else { return 0 }
        return headerMeasurer.height(of: profile, strip: replyStats != nil, model: model, width: width)
    }

    private func showHeader() {
        let header = collectionView.supplementaryView(forElementKind: ProfileHeaderElement.kind,
                                                      at: IndexPath(item: 0, section: 0)) as? ProfileHeaderElement
        header?.show(profile, stats: replyStats, model: model, width: layout.headerFrame?.width ?? 0)
    }

    /// On a profile's Replies tab, what its replies loaded add up to, shown at the foot of its card.
    private var replyStats: ReplyStats?

    /// The timeline is a profile's Replies tab (its key is X's address, then the tab).
    private static func isReplies(_ timeline: String) -> Bool {
        timeline.split(separator: ":").first?.hasSuffix("/with_replies") == true
    }

    /// Cards not measured yet (far below what is on screen) are measured a few at a time while the feed is still,
    /// so that their places are right by the time they are scrolled to without holding up the scrolling.
    func measureLater() {
        guard !measuring, layout.hasEstimates else { return }
        measuring = true
        let wait = max(0, 0.35 - Date().timeIntervalSince(lastScroll))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.measuring = false
            if Date().timeIntervalSince(self.lastScroll) < 0.3 { return self.measureLater() }
            let start = Date()
            var changed = false
            while Date().timeIntervalSince(start) < 0.008, self.layout.measureNextEstimate() { changed = true }
            if changed { self.layout.invalidateLayout() }
            self.measureLater()
        }
    }

    // MARK: Scrolling

    @objc private func scrolled() {
        guard !adjusting else { return }
        let offset = scrollView.contentView.bounds.minY + scrollView.contentInsets.top
        if offset != lastOffset {
            lastScroll = Date()
            model.noteScroll()
            toolbarFollowsScroll(from: lastOffset, to: offset)
            lastOffset = offset
        }
        // Cards about to come into view whose height is still an estimate are measured before they do.
        let visible = scrollView.contentView.bounds
        if visible.maxY + visible.height * 0.5 > layout.firstEstimateY { layout.invalidateLayout() }
        reportBottom()
    }

    /// Scrolling down hides the toolbar to give the cards the whole window; scrolling back up (or reaching the top)
    /// brings it back. Small movements either way are ignored, so it does not flicker.
    private func toolbarFollowsScroll(from old: CGFloat, to new: CGFloat) {
        if new < 24 {
            turn = new
            model.setToolbarHidden(false)
            return
        }
        let delta = new - old
        if Date().timeIntervalSince(model.toolbarChanged) < 0.5 {
            turn = new
            return
        }
        // A change of direction starts a new run.
        if (delta > 0) != (old > turn) { turn = old }
        if new - turn > 48 {
            model.setToolbarHidden(true)
        } else if turn - new > 48 {
            model.setToolbarHidden(false)
        }
    }

    /// The page keeps about three screens of cards ready below: the columns take many posts a screen, and X takes a
    /// moment to answer for more. The feed's height counts too, so the end being still in view after new cards
    /// arrived asks for more again.
    private func reportBottom() {
        let visible = scrollView.contentView.bounds
        guard visible.height > 0 else { return }
        let height = layout.contentHeight
        let near = height - visible.minY - visible.height <= visible.height * 3
        let rounded = (height / 200).rounded()
        guard bottomReport?.near != near || bottomReport?.height != rounded else { return }
        bottomReport = (near, rounded)
        model.nativeScrolled(nearBottom: near)
    }

    // MARK: Data source and delegate

    var allCards: [FeedCard] { cards }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        cards.count
    }

    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: CardItem.identifier, for: indexPath)
        if let item = item as? CardItem, indexPath.item < cards.count { item.show(cards[indexPath.item], model: model) }
        return item
    }

    func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                        at indexPath: IndexPath) -> NSView {
        let view = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: ProfileHeaderElement.identifier,
                                                        for: indexPath)
        (view as? ProfileHeaderElement)?.show(profile, stats: replyStats, model: model, width: layout.headerFrame?.width ?? 0)
        return view
    }

    func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem,
                        forRepresentedObjectAt indexPath: IndexPath) {
        guard let item = item as? CardItem, indexPath.item < cards.count else { return }
        let card = cards[indexPath.item]
        item.show(card, model: model)
        model.cardShown(card.members.map(\.path), true)
        // A card that just arrived fades in rather than appearing all at once.
        if let arrived = arrivals.removeValue(forKey: card.id), Date().timeIntervalSince(arrived) < 1.5 {
            item.fadeIn(rising: !reduceMotion)
        }
    }

    func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem,
                        forRepresentedObjectAt indexPath: IndexPath) {
        release(item)
    }

    /// A cell that went out of view lets its card go: its videos stop, and it holds no images while it waits.
    private func release(_ item: NSCollectionViewItem) {
        guard let item = item as? CardItem, let card = item.card else { return }
        model.cardShown(card.members.map(\.path), false)
        item.show(nil, model: model)
    }
}

// MARK: - Cells

/// A reused cell holding one card's SwiftUI view.
final class CardItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("card")
    private(set) var card: FeedCard?
    private let host = NSHostingView(rootView: CardCell(card: nil, model: nil))

    override func loadView() {
        // The cell is placed by the collection view: no constraints, and no safe area from the toolbar above.
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.wantsLayer = true
        view = host
    }

    func show(_ card: FeedCard?, model: ReaderModel) {
        guard card != self.card else { return }
        self.card = card
        host.rootView = CardCell(card: card, model: card == nil ? nil : model)
    }

    func fadeIn(rising: Bool) {
        guard let layer = view.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [fade]
        if rising {
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = 8
            rise.toValue = 0
            group.animations?.append(rise)
        }
        group.duration = 0.3
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "arrive")
    }
}

/// What a cell shows: its card at the top, or nothing while it waits to be reused. A cell given another card makes
/// its view afresh (`id`), so nothing of the previous card's state (a playing video, a pending like) carries over.
struct CardCell: View {
    let card: FeedCard?
    let model: ReaderModel?
    var fills = true

    var body: some View {
        if let card, let model {
            FeedCardView(card: card, model: model)
                .id(card.id)
                .frame(maxHeight: fills ? .infinity : nil, alignment: .top)
        }
    }
}

/// Works out the height of a card at a column's width, with an offscreen copy of the card's view.
@MainActor
final class CardMeasurer {
    private let model: ReaderModel
    private let host: NSHostingController<CardCell>

    init(model: ReaderModel) {
        self.model = model
        host = NSHostingController(rootView: CardCell(card: nil, model: nil, fills: false))
        host.sizingOptions = []
    }

    func height(of card: FeedCard, width: CGFloat) -> CGFloat {
        host.rootView = CardCell(card: card, model: model, fills: false)
        let height = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
        host.rootView = CardCell(card: nil, model: nil, fills: false)
        return ceil(height)
    }
}

// MARK: - Layout

/// The columns: each card keeps the column it was first given (so a card, and a video playing in it, does not move
/// because others arrived), and a new card goes to the column that is shortest so far.
///
/// A card's height is measured once for its content and the column's width. Cards on screen, above it and a little
/// below are measured before they are placed; those further down have an estimate until the controller measures
/// them while the feed is still.
final class FeedColumnsLayout: NSCollectionViewLayout {
    weak var source: FeedCollectionController?
    private(set) var frames: [CGRect] = []
    /// The profile card's place, above the columns; nil without one.
    private(set) var headerFrame: CGRect?
    private(set) var contentHeight: CGFloat = 0
    /// The top of the highest card whose height is still an estimate.
    private(set) var firstEstimateY = CGFloat.infinity
    private var width: CGFloat = 0
    private var columnCount = 0
    private var column: [String: Int] = [:]
    private var heights: [String: (card: FeedCard, width: CGFloat, height: CGFloat)] = [:]
    /// Cards with an estimated height, top first.
    private var estimates: [(card: FeedCard, width: CGFloat)] = []

    var hasEstimates: Bool { !estimates.isEmpty }

    /// Where each card is, by id, as last worked out.
    private var placed: [String: CGRect] = [:]
    /// Cards that came in among cards already seen, and the seen card they go after.
    private var later: [String: String] = [:]

    /// Cards came in among the others (X's list had them above cards already here). Cards that have been seen
    /// (above the bottom of the screen) stay where they are: one that came among them goes after the last of them.
    /// The cards after that, not seen yet, are given their columns again, so they read in X's order.
    func arrange(inserted: Set<Int>, in cards: [FeedCard], seenTo bottom: CGFloat) {
        guard let first = inserted.min(), first < cards.count - inserted.count else { return }
        let lastSeen = cards.indices.last { !inserted.contains($0) && (placed[cards[$0].id]?.minY ?? .infinity) < bottom }
        if let lastSeen {
            for index in inserted where index < lastSeen { later[cards[index].id] = cards[lastSeen].id }
        }
        for card in cards[max(first, (lastSeen ?? -1) + 1)...] { column[card.id] = nil }
    }

    func reset() {
        column = [:]
        placed = [:]
        later = [:]
        heights = [:]
        estimates = []
        frames = []
        firstEstimateY = .infinity
    }

    override func prepare() {
        super.prepare()
        compute()
    }

    @MainActor
    func compute() {
        guard let collectionView, let source else { return }
        let width = collectionView.enclosingScrollView?.contentView.bounds.width ?? collectionView.bounds.width
        guard width > 0 else { return }
        self.width = width
        let grid = FeedGrid(width: width)
        if grid.count != columnCount {
            columnCount = grid.count
            column = [:]
        }
        let visible = collectionView.visibleRect
        let measureTo = visible.maxY + max(visible.height, 600)
        let left = ((width - grid.contentWidth) / 2).rounded()
        let header = source.headerHeight(width: grid.contentWidth)
        headerFrame = header > 0 ? CGRect(x: left, y: grid.spacing, width: grid.contentWidth, height: header) : nil
        let firstTop = grid.spacing + (header > 0 ? header + grid.spacing : 0)
        var tops = Array(repeating: firstTop, count: grid.count)
        let cards = source.allCards
        var frames = Array(repeating: CGRect.zero, count: cards.count)
        estimates = []
        firstEstimateY = .infinity
        for position in Self.order(of: cards, later: later) {
            let card = cards[position]
            let index = column[card.id].flatMap { $0 < grid.count ? $0 : nil }
                ?? (tops.indices.min { tops[$0] < tops[$1] } ?? 0)
            column[card.id] = index
            let top = tops[index]
            let height: CGFloat
            if let known = heights[card.id], known.width == grid.columnWidth, known.card == card {
                height = known.height
            } else if top < measureTo {
                height = source.measure(card, width: grid.columnWidth)
                heights[card.id] = (card, grid.columnWidth, height)
            } else {
                height = Self.estimatedHeight(card, width: grid.columnWidth)
                estimates.append((card, grid.columnWidth))
                firstEstimateY = min(firstEstimateY, top)
            }
            frames[position] = CGRect(x: left + CGFloat(index) * (grid.columnWidth + grid.spacing), y: top,
                                      width: grid.columnWidth, height: height)
            tops[index] = top + height + grid.spacing
        }
        self.frames = frames
        placed = Dictionary(zip(cards.map(\.id), frames), uniquingKeysWith: { first, _ in first })
        // Room at the end for the status line under the cards.
        contentHeight = (tops.max() ?? firstTop) + 44
    }

    /// The order the cards are placed in: X's, except that a card that came among cards already seen comes after
    /// the last of them (see `arrange`).
    private static func order(of cards: [FeedCard], later: [String: String]) -> [Int] {
        guard !later.isEmpty else { return Array(cards.indices) }
        let index = Dictionary(cards.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var waiting: [String: [Int]] = [:]
        var order: [Int] = []
        order.reserveCapacity(cards.count)
        for (position, card) in cards.enumerated() {
            if let after = later[card.id], let target = index[after], target > position {
                waiting[after, default: []].append(position)
                continue
            }
            order.append(position)
            if let held = waiting.removeValue(forKey: card.id) { order += held }
        }
        return order
    }

    /// Measures the highest card that only has an estimate; false when there is none left.
    @MainActor
    func measureNextEstimate() -> Bool {
        guard let source, !estimates.isEmpty else { return false }
        let (card, width) = estimates.removeFirst()
        if let known = heights[card.id], known.width == width, known.card == card { return true }
        heights[card.id] = (card, width, source.measure(card, width: width))
        return true
    }

    override var collectionViewContentSize: NSSize {
        NSSize(width: width, height: contentHeight)
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        var attributes: [NSCollectionViewLayoutAttributes] = []
        if let headerFrame, headerFrame.intersects(rect),
           let header = layoutAttributesForSupplementaryView(ofKind: ProfileHeaderElement.kind,
                                                             at: IndexPath(item: 0, section: 0)) {
            attributes.append(header)
        }
        for (index, frame) in frames.enumerated() where frame.intersects(rect) {
            let item = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: index, section: 0))
            item.frame = frame
            attributes.append(item)
        }
        return attributes
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.item < frames.count else { return nil }
        let item = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
        item.frame = frames[indexPath.item]
        return item
    }

    override func layoutAttributesForSupplementaryView(ofKind elementKind: NSCollectionView.SupplementaryElementKind,
                                                       at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard elementKind == ProfileHeaderElement.kind, let headerFrame else { return nil }
        let header = NSCollectionViewLayoutAttributes(forSupplementaryViewOfKind: elementKind, with: indexPath)
        header.frame = headerFrame
        return header
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        abs(newBounds.width - width) > 0.5
    }

    private static func estimatedHeight(_ card: FeedCard, width: CGFloat) -> CGFloat {
        let textWidth = max(120, width - 82)
        return card.members.reduce(28) { total, post in
            var height: CGFloat = 84
            let lines = post.text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { lines, line in
                lines + max(1, Int(ceil(CGFloat(line.count) * 15 / textWidth)))
            }
            height += CGFloat(lines) * 21
            if let photo = post.photos.first { height += textWidth / max(0.5, min(2.5, photo.aspect)) + 8 }
            if let video = post.video { height += textWidth / max(0.5, min(2.5, video.aspect)) + 8 }
            if let link = post.link {
                height += (link.image == nil ? 0 : textWidth / max(1, link.aspect)) + (link.label == nil ? 60 : 110)
            }
            if post.quote != nil { height += 110 }
            return total + height
        }
    }
}
