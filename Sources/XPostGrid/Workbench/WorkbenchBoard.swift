import Foundation
import SwiftUI

/// What is on the workbench: the queue of posts waiting, and the cards placed on the workbench, in order. A post is
/// in one or the other: placing it takes it out of the queue, and taking it off puts it back at the queue's front.
@MainActor
final class WorkbenchBoard: ObservableObject {
    /// A post placed on the workbench, with its height as a card.
    struct Card: Identifiable, Equatable {
        let post: QueuedPost
        let height: CGFloat
        var id: String { post.id }
    }

    /// Between cards, side by side and one above the other.
    static let gap: CGFloat = 24

    // Until posts can be sent from the timeline: the home timeline's posts kept for development, or made-up ones
    // until some are kept.
    @Published var queue: [QueuedPost] = DevPostCache.queued.isEmpty ? QueuedPost.samples : DevPostCache.queued
    @Published private(set) var cards: [Card] = []
    /// Each post's height as a card, measured before it is placed (see WorkbenchView's measuring).
    @Published private(set) var heights: [String: CGFloat] = [:]
    private var filling = false

    func measured(_ id: String, height: CGFloat) {
        let height = min(max(height.rounded(.up), WorkbenchCard.heights.lowerBound), WorkbenchCard.heights.upperBound)
        if heights[id] != height { heights[id] = height }
    }

    /// Whether every queued post has been measured, so it can be placed.
    var queueMeasured: Bool { queue.allSatisfy { heights[$0.id] != nil } }

    /// Places queued posts, in order, as long as they end above `limit` (from the top of the cards) in a masonry
    /// `width` wide (see MasonryLayout, whose columns this works out the same way): each goes after the cards
    /// already placed, to the column that ends highest. A post that does not fit waits, and a shorter one after it
    /// may still go. Returns how many were placed.
    @discardableResult
    func fill(width: CGFloat, until limit: CGFloat) -> Int {
        // Placing cards lays the workbench out again at once, which may ask for more before this is done.
        guard !filling else { return 0 }
        filling = true
        defer { filling = false }
        let gap = Self.gap
        let columns = MasonryLayout.columns(in: width, columnWidth: WorkbenchCard.width, spacing: gap)
        var bottoms = Array(repeating: CGFloat(0), count: columns)
        for card in cards {
            let column = bottoms.indices.min { bottoms[$0] < bottoms[$1] } ?? 0
            bottoms[column] += card.height + gap
        }

        var placing: [Card] = []
        var waiting: [QueuedPost] = []
        for post in queue {
            let cardHeight = heights[post.id] ?? 240
            let column = bottoms.indices.min { bottoms[$0] < bottoms[$1] } ?? 0
            guard bottoms[column] + cardHeight <= limit else {
                waiting.append(post)
                continue
            }
            bottoms[column] += cardHeight + gap
            placing.append(Card(post: post, height: cardHeight))
        }
        // All at once, out of the queue first, so whatever the change brings on sees them placed.
        queue = waiting
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
            cards.append(contentsOf: placing)
        }
        return placing.count
    }

    /// Where each card placed so far stands in a masonry `width` wide, from the top of the cards (see
    /// MasonryLayout, which places them the same way).
    func frames(width: CGFloat) -> [CGRect] {
        let columns = MasonryLayout.columns(in: width, columnWidth: WorkbenchCard.width, spacing: Self.gap)
        var bottoms = Array(repeating: CGFloat(0), count: columns)
        return cards.map { card in
            let column = bottoms.indices.min { bottoms[$0] < bottoms[$1] } ?? 0
            let frame = CGRect(x: CGFloat(column) * (WorkbenchCard.width + Self.gap), y: bottoms[column],
                               width: WorkbenchCard.width, height: card.height)
            bottoms[column] += card.height + Self.gap
            return frame
        }
    }

    /// How tall the cards placed so far stand in a masonry `width` wide.
    func contentHeight(width: CGFloat) -> CGFloat {
        frames(width: width).map(\.maxY).max() ?? 0
    }

    /// Takes a card off the workbench and puts its post back at the front of the queue.
    func returnToQueue(_ id: String) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        let card = cards.remove(at: index)
        queue.insert(card.post, at: 0)
    }
}
