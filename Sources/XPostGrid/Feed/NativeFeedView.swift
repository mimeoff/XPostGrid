import SwiftUI

/// The timeline as native cards in Liquid Glass, laid out in columns of at least 380pt like the web cards.
struct NativeFeedView: View {
    @ObservedObject var model: ReaderModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(edge: .top)
    @State private var layout = ColumnLayout()
    /// Where the scrolling last changed direction; the toolbar hides or comes back once it has moved far enough.
    /// Not state: it changes on every frame of scrolling, and as state it would work out the whole feed again
    /// each time.
    @State private var scroll = ScrollTracking()

    /// Column sizes for the window's width: one full-width column on a narrow window, more columns of
    /// 340–560pt as it widens, and on a very wide window the columns stop growing and sit in the middle.
    private struct Grid {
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
            columnWidth = count == 1 ? min(available, 680) : min(even, maximum)
            contentWidth = columnWidth * CGFloat(count) + spacing * CGFloat(count - 1)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let grid = Grid(width: geometry.size.width)
            let spacing = grid.spacing
            let loadingFirstScreen = model.feed.posts.isEmpty && (!model.feed.status.isEmpty || model.startingUp)
            ScrollView {
                VStack(spacing: 12) {
                    ZStack(alignment: .top) {
                        if loadingFirstScreen {
                            // Until X's first page arrives there is nothing real to show, so no made-up cards
                            // either: one small indicator in the middle of the window.
                            FirstLoadIndicator(text: model.feed.status)
                                .frame(height: max(0, geometry.size.height - spacing * 2))
                                .transition(.opacity)
                        } else {
                            HStack(alignment: .top, spacing: spacing) {
                                ForEach(Array(columns(count: grid.count, width: grid.columnWidth).enumerated()),
                                        id: \.offset) { _, cards in
                                    LazyVStack(spacing: spacing) {
                                        ForEach(cards) { card in
                                            FeedCardView(card: card, model: model)
                                                .equatable()
                                                .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 8)))
                                        }
                                    }
                                    .frame(width: grid.columnWidth)
                                    // Each card fades in as it arrives instead of appearing all at once.
                                    .animation(.easeOut(duration: reduceMotion ? 0.15 : 0.3), value: cards.count)
                                }
                            }
                            // The first cards fade in as the indicator fades out, rising slightly into place.
                            .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 12)))
                        }
                    }
                    .frame(width: grid.contentWidth)
                    .frame(maxWidth: .infinity)
                    .animation(.smooth(duration: 0.25), value: grid.count)
                    .animation(.easeOut(duration: reduceMotion ? 0.15 : 0.4), value: loadingFirstScreen)
                    if !model.feed.status.isEmpty, !loadingFirstScreen {
                        Text(model.feed.status)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 8)
                    }
                }
                .padding(spacing)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                // The page keeps about a screen and a half of cards ready below. The content height is watched too,
                // so the end being still in view after new cards arrived asks for more again.
                let near = geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height
                    <= geometry.containerSize.height * 1.5
                return [near ? 1 : 0, (geometry.contentSize.height / 200).rounded()]
            } action: { _, value in
                model.nativeScrolled(nearBottom: value[0] == 1)
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { old, new in
                toolbarFollowsScroll(from: old, to: new)
            }
            .onChange(of: model.feed.timeline) {
                model.setToolbarHidden(false)
                position.scrollTo(edge: .top)
            }
        }
        .background(backdrop)
    }

    /// Scrolling down hides the toolbar to give the cards the whole window; scrolling back up (or reaching the top)
    /// brings it back. Small movements either way are ignored, so it does not flicker.
    private func toolbarFollowsScroll(from old: CGFloat, to new: CGFloat) {
        model.noteScroll()
        let scroll = self.scroll
        if new < 24 {
            scroll.turn = new
            model.setToolbarHidden(false)
            return
        }
        let delta = new - old
        if delta == 0 { return }
        if Date().timeIntervalSince(model.toolbarChanged) < 0.5 {
            scroll.turn = new
            return
        }
        // A change of direction starts a new run.
        if (delta > 0) != (old > scroll.turn) { scroll.turn = old }
        if new - scroll.turn > 48 {
            model.setToolbarHidden(true)
        } else if scroll.turn - new > 48 {
            model.setToolbarHidden(false)
        }
    }

    /// Each card keeps the column it was first given (so a card, and a video playing in it, is never rebuilt
    /// because others arrived); a new card goes to the column that is shortest so far, by an estimate of heights.
    private func columns(count: Int, width: CGFloat) -> [[FeedCard]] {
        layout.reset(count: count, width: width, timeline: model.feed.timeline)
        var columns = Array(repeating: [FeedCard](), count: count)
        var heights = Array(repeating: CGFloat(0), count: count)
        for card in model.feed.posts {
            let index = layout.column[card.id] ?? (heights.indices.min { heights[$0] < heights[$1] } ?? 0)
            layout.column[card.id] = index
            columns[index].append(card)
            heights[index] += layout.height(of: card) { estimatedHeight($0, width: width) } + 14
        }
        return columns
    }

    private func estimatedHeight(_ card: FeedCard, width: CGFloat) -> CGFloat {
        let textWidth = max(120, width - 82)
        return card.members.reduce(28) { total, post in
            var height: CGFloat = 84
            let lines = post.text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { lines, line in
                lines + max(1, Int(ceil(CGFloat(line.count) * 15 / textWidth)))
            }
            height += CGFloat(lines) * 21
            if let photo = post.photos.first { height += textWidth / max(0.5, min(2.5, photo.aspect)) + 8 }
            if let video = post.video { height += textWidth / max(0.5, min(2.5, video.aspect)) + 8 }
            if let link = post.link { height += (link.image == nil ? 0 : textWidth / max(1, link.aspect)) + 60 }
            if post.quote != nil { height += 110 }
            return total + height
        }
    }

    /// A soft tint behind the glass, so it has something to pick up.
    private var backdrop: some View {
        let dark = colorScheme == .dark
        return ZStack {
            (dark ? Color(red: 0.04, green: 0.06, blue: 0.08) : Color(red: 0.93, green: 0.95, blue: 0.97))
            RadialGradient(colors: [Color.blue.opacity(dark ? 0.28 : 0.22), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 700)
            RadialGradient(colors: [Color.pink.opacity(dark ? 0.16 : 0.16), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 600)
            RadialGradient(colors: [Color.teal.opacity(dark ? 0.16 : 0.16), .clear],
                           center: .bottom, startRadius: 0, endRadius: 700)
        }
        .ignoresSafeArea()
    }
}

/// Shown in the middle of the window while the first posts load: a spinner and what is happening.
private struct FirstLoadIndicator: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text.isEmpty ? L("正在加载帖子…", "Loading posts…") : text)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

final class ScrollTracking {
    var turn: CGFloat = 0
}

/// Remembers the column of each card until the number of columns or the timeline changes, and each card's
/// estimated height until it or the column width changes: the columns are worked out again whenever the view is,
/// e.g. when the toolbar hides, and would otherwise measure the text of every card each time.
final class ColumnLayout {
    var column: [String: Int] = [:]
    private var heights: [String: (card: FeedCard, height: CGFloat)] = [:]
    private var count = 0
    private var width: CGFloat = 0
    private var timeline = ""

    func reset(count: Int, width: CGFloat, timeline: String) {
        if width != self.width || timeline != self.timeline { heights = [:] }
        self.width = width
        guard count != self.count || timeline != self.timeline else { return }
        self.count = count
        self.timeline = timeline
        column = [:]
    }

    func height(of card: FeedCard, estimate: (FeedCard) -> CGFloat) -> CGFloat {
        if let cached = heights[card.id], cached.card == card { return cached.height }
        let height = estimate(card)
        heights[card.id] = (card, height)
        return height
    }
}
