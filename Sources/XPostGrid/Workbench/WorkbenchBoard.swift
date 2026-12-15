import AppKit
import Combine
import SwiftUI

/// What is on the workbench: the queue of the home timeline's posts still waiting, in X's order, and the cards on
/// the desk, in order, each with where it stands. Placing a post takes it out of the queue. Posts come in as the
/// home timeline's page shows them (see `receive`); each comes once.
///
/// The cards stand in a masonry: columns of one width, as many as `width` holds, centred in it, each card in the
/// column that ended highest when it was placed. Every card's height is known before it is placed (measured), so
/// where each stands is worked out here, once, and kept: the workbench draws only the cards near what is in view,
/// at their places, and the rest are numbers (see WorkbenchView).
///
/// What is on it is kept between launches (see Saving): the workbench opens as it was left, and the timeline's new
/// posts join its queue.
@MainActor
final class WorkbenchBoard: ObservableObject {
    /// A post placed on the workbench, where it stands (from the top left of the cards) and when it came.
    struct Card: Identifiable, Equatable {
        var post: QueuedPost
        var frame: CGRect
        /// The column it stands in, kept while the desk has as many columns.
        var column = 0
        let placed: Date
        var id: String { post.id }
    }

    /// Between cards, side by side and one above the other.
    static let gap: CGFloat = 24
    static var columnWidth: CGFloat { WorkbenchCard.width }

    @Published private(set) var queue: [QueuedPost] = []
    /// Every post that has come in, wherever it is now (queued, on the desk, dropped), so none comes twice.
    private var known = Set<String>()
    @Published private(set) var cards: [Card] = []
    /// Each post's height as a card, measured before it is placed (see WorkbenchView's measuring).
    @Published private(set) var heights: [String: CGFloat] = [:]
    /// How tall the cards stand, from the top of the first to the bottom of the lowest.
    @Published private(set) var contentHeight: CGFloat = 0

    /// What the posts whose cards have been scrolled past (read, or at least seen) add up to, over every launch.
    @Published private(set) var stats = WorkbenchStats()
    /// The cards on the desk seen, so none is counted twice.
    private var seenIDs = Set<String>()

    /// The width the masonry has; setting another lays the cards out again (more or fewer columns).
    private(set) var width: CGFloat = 0
    /// Where each column ends so far, the gap after its last card included.
    private var bottoms: [CGFloat] = [0]
    private var left: CGFloat = 0

    init() {
        restore()
        // Kept a moment after each change (changes come in runs), and when the app quits.
        saving = objectWillChange
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.save() }
        quitting = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    func measured(_ id: String, height: CGFloat) {
        let height = min(max(height.rounded(.up), WorkbenchCard.heights.lowerBound), WorkbenchCard.heights.upperBound)
        if heights[id] != height { heights[id] = height }
        // A card on the desk measured again takes its new height, and the cards below it in its column close up or
        // make room. Every card stays in its column (see relayout): sending later cards to other columns would shift
        // the whole desk at every change (the columns seemed to flicker as it scrolled).
        if let index = cards.firstIndex(where: { $0.id == id }), cards[index].frame.height != height {
            withAnimation(.smooth(duration: 0.25)) { relayout(changing: index, to: height) }
        }
    }

    /// The cards to measure: posts waiting, and posts on the desk whose content changed since.
    var unmeasured: [QueuedPost] {
        (queue + cards.map(\.post)).filter { heights[$0.id] == nil }
    }

    /// Whether a new version of a post may be another height: what it says or carries changed, not only its counts.
    private static func reshapes(_ old: QueuedPost, _ new: QueuedPost) -> Bool {
        old.text != new.text || old.feed?.note != new.feed?.note || old.content != new.content
            || old.showMore != new.showMore || old.following.count != new.following.count
            || zip(old.following, new.following).contains { reshapes($0, $1) }
    }

    /// The next post to be dealt: the first queued that is measured and whole, its translation come (one still
    /// being translated waits, the posts behind it going first, so it reaches the desk translated and keeps its
    /// height there), or that has waited long enough for it.
    var nextID: String? {
        let waited = Date().addingTimeInterval(-10)
        return queue.first { post in
            heights[post.id] != nil && (!post.translating || (arrived[post.id] ?? .distantPast) < waited)
        }?.id
    }

    /// When each queued post came in.
    private var arrived: [String: Date] = [:]

    /// Takes in the home timeline's cards, as its page sends them (all it holds, each time): posts not seen before
    /// join the end of the queue, in X's order; a post still queued takes X's latest version of it (its counts, a
    /// picture that came late), and is measured again if it changed; a post on the desk takes it too (its counts,
    /// whether it is liked), keeping its place, and its height unless what it shows changed. Each of X's cards is one
    /// post here, the card's later posts (a thread) following its first.
    func receive(_ cards: [FeedCard]) {
        var queue = self.queue
        var placed = self.cards
        var index = Dictionary(uniqueKeysWithValues: queue.enumerated().map { ($1.id, $0) })
        let onDesk = Dictionary(uniqueKeysWithValues: placed.enumerated().map { ($1.id, $0) })
        for card in cards {
            guard let queued = QueuedPost(card: card).map(tagged) else { continue }
            noteLikes(queued)
            let id = queued.id
            if known.contains(id) {
                if let at = index[id], queue[at] != queued {
                    queue[at] = queued
                    heights[id] = nil
                } else if let at = onDesk[id], placed[at].post != queued {
                    // What it shows changed (shown in the original, translated, more of the thread): measured again.
                    if Self.reshapes(placed[at].post, queued) { heights[id] = nil }
                    placed[at].post = queued
                }
                continue
            }
            known.insert(id)
            arrived[id] = .now
            index[id] = queue.count
            queue.append(queued)
        }
        if queue != self.queue { self.queue = queue }
        if placed != self.cards { self.cards = placed }
    }

    /// Where the next card would go: the top of the column that ends highest.
    var nextTop: CGFloat { bottoms.min() ?? 0 }

    func setWidth(_ width: CGFloat) {
        guard width != self.width else { return }
        self.width = width
        relayout()
    }

    /// Takes a waiting post out of the queue and places its card where the next card goes. Returns whether it was
    /// waiting.
    @discardableResult
    func placeNow(_ id: String) -> Bool {
        guard let at = queue.firstIndex(where: { $0.id == id }) else { return false }
        let post = queue.remove(at: at)
        arrived[id] = nil
        let (frame, column) = place(height: heights[id] ?? 240)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
            cards.append(Card(post: post, frame: frame, column: column, placed: .now))
        }
        updateContentHeight()
        return true
    }

    /// Drops a waiting post from the queue, unread.
    func discard(_ id: String) {
        queue.removeAll { $0.id == id }
    }

    /// How the posts' authors stand with the signed-in account (see RelationStore.ties), for the cards' tags, and
    /// the account's own handle; none until both have been read.
    @Published var ties: [String: RelationStore.Tie] = [:] {
        didSet { retag() }
    }
    var ownHandle: String?

    enum Relation { case unknown, own, mutual, following, follower, stranger }

    /// The post with its author's relation worked out, as it is queued.
    func tagged(_ post: QueuedPost) -> QueuedPost {
        var post = post
        post.relation = relation(of: post)
        return post
    }

    /// Works the relations out again for every post, queued or on the desk, once the ties are read (or change).
    private func retag() {
        let queue = self.queue.map(tagged)
        if queue != self.queue { self.queue = queue }
        var cards = self.cards
        for index in cards.indices { cards[index].post = tagged(cards[index].post) }
        if cards != self.cards { self.cards = cards }
    }

    /// Ties as X's own responses gave them with the posts (see reader:ties): they come ahead of the record's.
    private var apiTies: [String: RelationStore.Tie] = [:]

    func learn(ties found: [String: RelationStore.Tie]) {
        var changed = false
        for (handle, tie) in found where apiTies[handle] != tie {
            apiTies[handle] = tie
            changed = true
        }
        if apiTies.count > Self.keptKnown { apiTies = Dictionary(uniqueKeysWithValues: apiTies.prefix(Self.keptKnown).map { ($0.key, $0.value) }) }
        if changed { retag() }
    }

    func relation(of post: QueuedPost) -> Relation { relation(ofHandle: post.author.handle) }

    func relation(ofHandle handle: String) -> Relation {
        let handle = (handle.hasPrefix("@") ? String(handle.dropFirst()) : handle).lowercased()
        if let own = ownHandle, handle == own.lowercased() { return .own }
        let tie = apiTies[handle] ?? ties[handle]
        guard tie != nil || !ties.isEmpty else { return .unknown }
        guard let tie else { return .stranger }
        return tie.followsMe && tie.iFollow ? .mutual : tie.iFollow ? .following : tie.followsMe ? .follower : .stranger
    }

    // MARK: Notifications

    /// The notifications waiting, the oldest first (the next out), in the queue beside the posts'.
    @Published private(set) var notices: [XNotice] = []
    /// Every notification queued since the workbench opened, taken or dropped ones too, so each is queued once.
    private var knownNotices = Set<String>()

    /// Queues the notifications not queued before (X's list, newest first: the oldest of them is queued first).
    /// Takes in X's newest notifications (newest first, as X lists them): new ones join the queue, the oldest
    /// first; later news of a thing already queued (more people liked a post) takes the place of the earlier one
    /// rather than coming twice, unless that one has been opened. The queue keeps the latest `keptNotices`.
    func receive(notices fetched: [XNotice]) {
        var notices = self.notices
        for notice in fetched.reversed() where knownNotices.insert(notice.id).inserted {
            if let index = notices.firstIndex(where: { !openedNotices.contains($0.id) && NoticeCenter.sameSubject($0, notice) }) {
                notices[index] = notice
            } else {
                notices.append(notice)
            }
        }
        if notices.count > Self.keptNotices { notices.removeFirst(notices.count - Self.keptNotices) }
        if notices != self.notices { self.notices = notices }
    }

    private static let keptNotices = 60

    func discardNotice(_ id: String) {
        notices.removeAll { $0.id == id }
        openedNotices.remove(id)
    }

    /// The notifications in the queue that have been opened: they stay, marked read, until dropped.
    @Published private(set) var openedNotices = Set<String>()

    func markOpened(_ id: String) {
        openedNotices.insert(id)
    }

    // MARK: Where it was read to

    /// How far down the cards the top of what is in view is (from the top of the cards), as the desk scrolls.
    private var scrollTop: CGFloat = 0
    /// Where the desk was read to when the app last quit, until the desk has been taken back there.
    private var savedAnchor: (id: String, offset: CGFloat)?

    private var scrollSave: Task<Void, Never>?

    /// The desk scrolled: where it is read to is kept a moment after it stops.
    func noteScroll(top: CGFloat) {
        scrollTop = top
        guard savedAnchor == nil else { return }
        scrollSave?.cancel()
        scrollSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// The desk is back where it was read to (or there was nowhere to go back to): from now on where it is read to
    /// is where it is.
    func restored() {
        savedAnchor = nil
    }

    /// Where the desk is read to: the card at the top of what is in view (the leftmost one there), and how far
    /// down it the top is. Kept by card, not by length: the desk may be laid out again at another width.
    private var anchor: (id: String, offset: CGFloat)? {
        if let savedAnchor { return savedAnchor }
        let line = scrollTop
        guard line > 0, let card = cards
            .filter({ $0.frame.minY <= line && line < $0.frame.maxY + Self.gap })
            .min(by: { $0.frame.minX < $1.frame.minX }) else { return nil }
        return (card.id, line - card.frame.minY)
    }

    /// How far down the cards the desk should open: where it was read to, as the cards stand now.
    var readTop: CGFloat? {
        guard let anchor, let card = cards.first(where: { $0.id == anchor.id }) else { return nil }
        return max(0, card.frame.minY + min(anchor.offset, card.frame.height))
    }

    // MARK: What the account did

    /// The posts the account liked (as X says with each post that comes in: its like button on), by path; one it
    /// unliked leaves.
    @Published private(set) var liked = Set<String>()
    /// The posts the account replied to, by id: replies made in the reply sheet, and posts whose conversation shows
    /// one of its replies.
    @Published private(set) var replied = Set<String>()

    private func noteLikes(_ post: QueuedPost) {
        if let like = post.feed?.actions["like"], liked.contains(post.id) != like.active {
            if like.active { liked.insert(post.id) } else { liked.remove(post.id) }
        }
        post.following.forEach(noteLikes)
    }

    func noteReplied(to id: String) {
        if !replied.contains(id) { replied.insert(id) }
    }

    /// Notes the cards that stand wholly above `line` (from the top of the cards) as seen.
    func markSeen(above line: CGFloat) {
        var stats = self.stats
        for card in cards where card.frame.maxY <= line && !seenIDs.contains(card.id) {
            seenIDs.insert(card.id)
            stats.add(card.post.author, WorkbenchStats.kind(of: card.post))
        }
        if stats.passed != self.stats.passed { self.stats = stats }
    }

    /// The cards that stand, even in part, between `top` and `bottom` (from the top of the cards).
    func cards(from top: CGFloat, to bottom: CGFloat) -> [Card] {
        cards.filter { $0.frame.maxY > top && $0.frame.minY < bottom }
    }

    // MARK: Placing

    /// Where a card of `height` goes: at the bottom of `column`, or of the column that ends highest.
    private func place(height: CGFloat, in column: Int? = nil) -> (CGRect, Int) {
        let column = column ?? bottoms.indices.min { bottoms[$0] < bottoms[$1] } ?? 0
        let frame = CGRect(x: left + CGFloat(column) * (Self.columnWidth + Self.gap), y: bottoms[column],
                           width: Self.columnWidth, height: height)
        bottoms[column] += height + Self.gap
        return (frame, column)
    }

    /// Lays the cards out at the width the desk has (one of them, at `index`, taking another height): each in the
    /// column it stood in while the desk has as many columns, else from the start, each where the next card goes.
    private func relayout(changing index: Int? = nil, to height: CGFloat = 0) {
        let count = max(1, Int((width + Self.gap) / (Self.columnWidth + Self.gap)))
        let used = CGFloat(count) * (Self.columnWidth + Self.gap) - Self.gap
        left = max(0, (width - used) / 2)
        let keep = count == bottoms.count
        bottoms = Array(repeating: 0, count: count)
        // Laid out in a copy, assigned once: one change published, not one for each card.
        var cards = self.cards
        if let index { cards[index].frame.size.height = height }
        for at in cards.indices {
            let column = keep && cards[at].column < count ? cards[at].column : nil
            (cards[at].frame, cards[at].column) = place(height: cards[at].frame.height, in: column)
        }
        if cards != self.cards { self.cards = cards }
        updateContentHeight()
    }

    private func updateContentHeight() {
        let height = max(0, (bottoms.max() ?? 0) - Self.gap)
        if contentHeight != height { contentHeight = height }
    }

    // MARK: Saving

    /// What an earlier version kept of each post seen, in place of the running stats.
    private struct SeenRecord: Codable {
        let id: String
        let author: QueuedPost.Author
        let kind: WorkbenchStats.Kind
    }

    private var saving: AnyCancellable?
    private var quitting: NSObjectProtocol?

    /// What is kept between launches. Each post as the page sent it (its card's posts), so it is read back with
    /// the app's latest reading of them.
    private struct Saved: Codable {
        var desk: [[FeedPost]]
        var queue: [[FeedPost]]
        /// The cards on the desk seen.
        var seen: [String]
        var stats: WorkbenchStats?
        /// What an earlier version kept instead of `stats`: read once, to carry the count over.
        var seenRecords: [SeenRecord]?
        var heights: [String: CGFloat]
        var known: [String]
        var notices: [XNotice]
        var knownNotices: [String]
        var openedNotices: [String]?
        var ties: [String: [Bool]]?
        var anchor: String?
        var anchorOffset: Double?
        var liked: [String]?
        var replied: [String]?
    }

    /// The most cards kept on the desk (the latest), and posts and notifications remembered as come in.
    private static let keptCards = 400
    private static let keptKnown = 5000

    private static var file: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("XPostGrid", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("workbench.json")
    }

    private static func members(_ post: QueuedPost) -> [FeedPost] {
        ([post.feed] + post.following.map(\.feed)).compactMap { $0 }
    }

    private func save() {
        let desk = cards.suffix(Self.keptCards).map(\.post)
        let kept = Set((desk + queue).map(\.id))
        let saved = Saved(desk: desk.map(Self.members),
                          queue: queue.map(Self.members),
                          seen: desk.map(\.id).filter(seenIDs.contains),
                          stats: stats,
                          heights: heights.filter { kept.contains($0.key) },
                          known: Array(known.prefix(Self.keptKnown)),
                          notices: notices,
                          knownNotices: Array(knownNotices.prefix(Self.keptKnown)),
                          openedNotices: Array(openedNotices),
                          ties: apiTies.mapValues { [$0.followsMe, $0.iFollow] },
                          anchor: anchor?.id, anchorOffset: anchor.map { Double($0.offset) },
                          liked: Array(liked), replied: Array(replied))
        do {
            try JSONEncoder().encode(saved).write(to: Self.file, options: .atomic)
        } catch {
            NSLog("WORKBENCH cannot save: %@", "\(error)")
        }
    }

    /// Puts back what was on the workbench when the app last quit: the desk's cards (laid out again once the
    /// workbench has its width), the queues, what had been seen.
    private func restore() {
        guard let data = try? Data(contentsOf: Self.file),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        let post = { (members: [FeedPost]) -> QueuedPost? in
            guard let first = members.first else { return nil }
            return QueuedPost(card: FeedCard(id: first.path, members: members))
        }
        heights = saved.heights
        let desk = saved.desk.compactMap(post)
        cards = desk.map { Card(post: $0, frame: CGRect(x: 0, y: 0, width: Self.columnWidth,
                                                        height: heights[$0.id] ?? 240),
                                placed: .distantPast) }
        queue = saved.queue.compactMap(post)
        seenIDs = Set(saved.seen)
        if let kept = saved.stats {
            stats = kept
        } else {
            // Counted again from what an earlier version kept: its records of the posts seen, or failing those
            // the cards on the desk seen.
            let records = saved.seenRecords
                ?? desk.filter { seenIDs.contains($0.id) }.map { SeenRecord(id: $0.id, author: $0.author, kind: WorkbenchStats.kind(of: $0)) }
            records.forEach { stats.add($0.author, $0.kind) }
            seenIDs.formUnion(records.map(\.id))
        }
        known = Set(saved.known).union(desk.map(\.id)).union(queue.map(\.id))
        notices = saved.notices
        knownNotices = Set(saved.knownNotices).union(notices.map(\.id))
        // Opened ones were dealt with (their sheet closed when the app quit, if not before).
        let opened = Set(saved.openedNotices ?? [])
        notices.removeAll { opened.contains($0.id) }
        if let id = saved.anchor, let offset = saved.anchorOffset { savedAnchor = (id, CGFloat(offset)) }
        liked = Set(saved.liked ?? [])
        replied = Set(saved.replied ?? [])
        (cards.map(\.post) + queue).forEach(noteLikes)
        apiTies = (saved.ties ?? [:]).compactMapValues { $0.count == 2 ? RelationStore.Tie(followsMe: $0[0], iFollow: $0[1]) : nil }
        relayout()
    }
}
