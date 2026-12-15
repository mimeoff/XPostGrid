import Foundation
import SwiftUI

/// What is on the workbench: the queue of the home timeline's posts still waiting, in X's order, and the cards on
/// the desk, in order, each with where it stands. Placing a post takes it out of the queue. Posts come in as the
/// home timeline's page shows them (see `receive`); each comes once.
///
/// The cards stand in a masonry: columns of one width, as many as `width` holds, centred in it, each card in the
/// column that ended highest when it was placed. Every card's height is known before it is placed (measured), so
/// where each stands is worked out here, once, and kept: the workbench draws only the cards near what is in view,
/// at their places, and the rest are numbers (see WorkbenchView).
@MainActor
final class WorkbenchBoard: ObservableObject {
    /// A post placed on the workbench, where it stands (from the top left of the cards) and when it came.
    struct Card: Identifiable, Equatable {
        var post: QueuedPost
        var frame: CGRect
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

    /// The posts whose cards have been scrolled past (read, or at least seen), in that order, each once.
    @Published private(set) var seen: [QueuedPost] = []
    private var seenIDs = Set<String>()

    /// The width the masonry has; setting another lays the cards out again (more or fewer columns).
    private(set) var width: CGFloat = 0
    /// Where each column ends so far, the gap after its last card included.
    private var bottoms: [CGFloat] = [0]
    private var left: CGFloat = 0

    func measured(_ id: String, height: CGFloat) {
        let height = min(max(height.rounded(.up), WorkbenchCard.heights.lowerBound), WorkbenchCard.heights.upperBound)
        if heights[id] != height { heights[id] = height }
        // A card on the desk measured again takes its new height, and the cards close up or make room.
        if let index = cards.firstIndex(where: { $0.id == id }), cards[index].frame.height != height {
            cards[index].frame.size.height = height
            withAnimation(.smooth(duration: 0.3)) { relayout() }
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

    /// Whether the next post to be placed has been measured, so it can be.
    var nextMeasured: Bool { queue.first.map { heights[$0.id] != nil } ?? false }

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
            guard let queued = QueuedPost(card: card) else { continue }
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

    /// Takes the post at the front of the queue and places its card where the next card goes. Returns whether
    /// there was one.
    @discardableResult
    func placeNext() -> Bool {
        guard !queue.isEmpty else { return false }
        let post = queue.removeFirst()
        let frame = place(height: heights[post.id] ?? 240)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
            cards.append(Card(post: post, frame: frame, placed: .now))
        }
        updateContentHeight()
        return true
    }

    /// Takes a waiting post out of the queue and places it on the desk at once, ahead of the rest.
    func placeNow(_ id: String) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.insert(queue.remove(at: index), at: 0)
        placeNext()
    }

    /// Drops a waiting post from the queue, unread.
    func discard(_ id: String) {
        queue.removeAll { $0.id == id }
    }

    // MARK: Notifications

    /// The notifications waiting, the oldest first (the next out), in the queue beside the posts'.
    @Published private(set) var notices: [XNotice] = []
    /// Every notification queued since the workbench opened, taken or dropped ones too, so each is queued once.
    private var knownNotices = Set<String>()

    /// Queues the notifications not queued before (X's list, newest first: the oldest of them is queued first).
    func receive(notices fetched: [XNotice]) {
        let fresh = fetched.filter { knownNotices.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        notices.append(contentsOf: fresh.reversed())
    }

    func discardNotice(_ id: String) {
        notices.removeAll { $0.id == id }
    }

    /// Notes the cards that stand wholly above `line` (from the top of the cards) as seen.
    func markSeen(above line: CGFloat) {
        for card in cards where card.frame.maxY <= line && !seenIDs.contains(card.id) {
            seenIDs.insert(card.id)
            seen.append(card.post)
        }
    }

    /// The cards that stand, even in part, between `top` and `bottom` (from the top of the cards).
    func cards(from top: CGFloat, to bottom: CGFloat) -> [Card] {
        cards.filter { $0.frame.maxY > top && $0.frame.minY < bottom }
    }

    // MARK: Placing

    private func place(height: CGFloat) -> CGRect {
        let column = bottoms.indices.min { bottoms[$0] < bottoms[$1] } ?? 0
        let frame = CGRect(x: left + CGFloat(column) * (Self.columnWidth + Self.gap), y: bottoms[column],
                           width: Self.columnWidth, height: height)
        bottoms[column] += height + Self.gap
        return frame
    }

    private func relayout() {
        let count = max(1, Int((width + Self.gap) / (Self.columnWidth + Self.gap)))
        let used = CGFloat(count) * (Self.columnWidth + Self.gap) - Self.gap
        left = max(0, (width - used) / 2)
        bottoms = Array(repeating: 0, count: count)
        for index in cards.indices {
            cards[index].frame = place(height: cards[index].frame.height)
        }
        updateContentHeight()
    }

    private func updateContentHeight() {
        let height = max(0, (bottoms.max() ?? 0) - Self.gap)
        if contentHeight != height { contentHeight = height }
    }
}
