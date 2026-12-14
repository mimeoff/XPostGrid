import SwiftUI

/// Columns of one width, as many as the width offered holds, centred in it; each view goes to the column that ends
/// highest so far, at its own height (a masonry). WorkbenchBoard.fill works out the same columns ahead, to know
/// what fits on screen: the two must place alike.
struct MasonryLayout: Layout {
    var columnWidth: CGFloat
    var spacing: CGFloat

    static func columns(in width: CGFloat, columnWidth: CGFloat, spacing: CGFloat) -> Int {
        max(1, Int((width + spacing) / (columnWidth + spacing)))
    }

    struct Cache {
        var width: CGFloat = -1
        var frames: [CGRect] = []
        var height: CGFloat = 0
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? columnWidth
        arrange(width: width, subviews: subviews, cache: &cache)
        return CGSize(width: width, height: cache.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        arrange(width: bounds.width, subviews: subviews, cache: &cache)
        for (subview, frame) in zip(subviews, cache.frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews, cache: inout Cache) {
        guard cache.width != width || cache.frames.count != subviews.count else { return }
        let count = Self.columns(in: width, columnWidth: columnWidth, spacing: spacing)
        let used = CGFloat(count) * (columnWidth + spacing) - spacing
        let left = max(0, (width - used) / 2)
        var bottoms = Array(repeating: CGFloat(0), count: count)
        var frames: [CGRect] = []
        for subview in subviews {
            let height = subview.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
            let column = bottoms.indices.min { bottoms[$0] < bottoms[$1] } ?? 0
            frames.append(CGRect(x: left + CGFloat(column) * (columnWidth + spacing), y: bottoms[column],
                                 width: columnWidth, height: height))
            bottoms[column] += height + spacing
        }
        cache = Cache(width: width, frames: frames, height: max(0, (bottoms.max() ?? 0) - spacing))
    }
}
