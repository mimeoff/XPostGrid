import Foundation
import SwiftUI

/// What is on the workbench, where posts sent from the timeline are dealt with: the inbox (`queue`) of posts waiting,
/// the cards on the desk being read, in order, each with where it stands, and what became of the posts dealt with
/// (kept, put off till later, done). A post is in one place at a time: placing it takes it out of the inbox; dealing
/// with it takes it off the desk (kept or done), or back to the end of the inbox (later).
///
/// The cards stand in a masonry: columns of one width, as many as `width` holds, centred in it, each card in the
/// column that ended highest when it was placed. Every card's height is known before it is placed (measured), so
/// where each stands is worked out here, once, and kept: the workbench draws only the cards near what is in view,
/// at their places, and the rest are numbers (see WorkbenchView).
@MainActor
final class WorkbenchBoard: ObservableObject {
    /// A post placed on the workbench, where it stands (from the top left of the cards) and when it came.
    struct Card: Identifiable, Equatable {
        let post: QueuedPost
        var frame: CGRect
        let placed: Date
        var id: String { post.id }
    }

    /// Between cards, side by side and one above the other.
    static let gap: CGFloat = 24
    static var columnWidth: CGFloat { WorkbenchCard.width }

    // Until posts can be sent from the timeline: the home timeline's posts kept for development, or made-up ones
    // until some are kept.
    @Published var queue: [QueuedPost] = DevPostCache.queued.isEmpty ? QueuedPost.samples : DevPostCache.queued
    @Published private(set) var cards: [Card] = []
    /// Each post's height as a card, measured before it is placed (see WorkbenchView's measuring).
    @Published private(set) var heights: [String: CGFloat] = [:]
    /// How tall the cards stand, from the top of the first to the bottom of the lowest.
    @Published private(set) var contentHeight: CGFloat = 0

    /// What can become of a post on the desk.
    enum Outcome { case kept, later, done }

    /// The posts kept, in the order they were.
    @Published private(set) var kept: [QueuedPost] = []
    @Published private(set) var doneCount = 0
    @Published private(set) var laterCount = 0
    /// The posts whose cards have been scrolled past (read, or at least seen), in that order, each once.
    @Published private(set) var seen: [QueuedPost] = []
    private var seenIDs = Set<String>()

    /// The posts dealt with: kept or done (a post put off is back in the inbox).
    var dealtWith: Int { kept.count + doneCount }
    /// Every post on the workbench this session: waiting, on the desk, or dealt with.
    var total: Int { queue.count + cards.count + dealtWith }

    /// The width the masonry has; setting another lays the cards out again (more or fewer columns).
    private(set) var width: CGFloat = 0
    /// Where each column ends so far, the gap after its last card included.
    private var bottoms: [CGFloat] = [0]
    private var left: CGFloat = 0

    func measured(_ id: String, height: CGFloat) {
        let height = min(max(height.rounded(.up), WorkbenchCard.heights.lowerBound), WorkbenchCard.heights.upperBound)
        if heights[id] != height { heights[id] = height }
    }

    /// Whether every queued post has been measured, so it can be placed.
    var queueMeasured: Bool { queue.allSatisfy { heights[$0.id] != nil } }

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

    /// Deals with a card on the desk: takes it off, and the cards after it close up.
    func resolve(_ id: String, as outcome: Outcome) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        let post = cards.remove(at: index).post
        switch outcome {
        case .kept: kept.append(post)
        case .done: doneCount += 1
        case .later:
            queue.append(post)
            laterCount += 1
        }
        relayout()
    }

    /// Takes a waiting post out of the inbox and places it on the desk at once, ahead of the rest.
    func placeNow(_ id: String) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.insert(queue.remove(at: index), at: 0)
        placeNext()
    }

    /// Drops a waiting post from the inbox, unread.
    func discard(_ id: String) {
        queue.removeAll { $0.id == id }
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
