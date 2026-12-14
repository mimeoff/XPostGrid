import SwiftUI

/// The workbench, shown over X's home page from the sidebar: the cards placed on it in a masonry that scrolls
/// (MasonryLayout), on a dotted backdrop, with the queue of posts sent to it along the bottom. When it opens, the
/// queued posts fill the screen (see WorkbenchBoard.fill); scrolling to within a screen of the end places the next
/// screen's worth below, as a timeline loads more.
struct WorkbenchView: View {
    @StateObject private var board = WorkbenchBoard()
    /// The room the cards have on screen: the scroll view's width, and its height between the bars.
    @State private var room: CGSize = .zero
    @State private var filledOnce = false
    /// How far down the content the bottom of what is in view is (the queue's room left out).
    @State private var visibleBottom: CGFloat = 0
    /// How far down the content the top of what is in view is (the stats bar's room left out).
    @State private var visibleTop: CGFloat = 0

    private static let margin: CGFloat = 24

    var body: some View {
        ScrollView(.vertical) {
            MasonryLayout(columnWidth: WorkbenchCard.width, spacing: WorkbenchBoard.gap) {
                ForEach(board.cards) { card in
                    WorkbenchCard(post: card.post, height: card.height)
                        .contextMenu {
                            Button(L("放回队列", "Back to Queue"), systemImage: "tray.and.arrow.down") {
                                withAnimation(.smooth(duration: 0.25)) { board.returnToQueue(card.id) }
                            }
                        }
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .padding(Self.margin)
            // While posts are queued, a little taller than the screen, so there is always a scroll to bring more.
            .frame(minHeight: board.queue.isEmpty ? nil : room.height + Self.margin * 2 + 80, alignment: .top)
        }
        .onScrollGeometryChange(for: CGSize.self) { geometry in
            // The container's size leaves out the bars and the queue (the content insets) already.
            CGSize(width: geometry.containerSize.width - Self.margin * 2, height: geometry.containerSize.height - Self.margin * 2)
        } action: { _, size in
            room = size
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.visibleRect.minY + geometry.contentInsets.top
        } action: { _, top in
            visibleTop = top
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.visibleRect.maxY - geometry.contentInsets.bottom
        } action: { _, bottom in
            // Only on the way down: the bounce back from the end (or a scroll up) asks for nothing.
            let down = bottom > visibleBottom
            visibleBottom = bottom
            if down { loadIfNearEnd() }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            WorkbenchStatsBar(stats: stats)
                .padding(.top, 8)
                .padding(.bottom, 10)
                .padding(.horizontal, 80)
                .frame(maxWidth: .infinity)
                // The cards fade out as they pass under the bar, so it reads over them.
                .background {
                    TopFade().ignoresSafeArea(edges: .top)
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            QueueTray(posts: $board.queue)
                .padding(16)
        }
        .background { DottedBackdrop().ignoresSafeArea() }
        .background(PostMeasure(board: board))
        .task(id: room) {
            // Once, when the workbench knows how much room it has: after the window has stopped laying itself out
            // (its size and bars settle over the first moments), and once the queued posts have been measured.
            guard !filledOnce, room.width > 0, room.height > 0 else { return }
            try? await Task.sleep(for: .milliseconds(300))
            for _ in 0..<20 where !board.queueMeasured {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled, !filledOnce else { return }
            filledOnce = true
            board.fill(width: room.width, until: room.height)
        }
    }
}

extension WorkbenchView {
    /// The posts whose cards are wholly above what is in view, added up.
    fileprivate var stats: WorkbenchStats {
        let frames = board.frames(width: room.width)
        let passed = zip(board.cards, frames).filter { Self.margin + $1.maxY <= visibleTop }.map(\.0.post)
        return WorkbenchStats(passed: passed, placed: board.cards.count, queued: board.queue.count)
    }

    /// As the reader scrolls down to within a third of a screen of the cards' end, places one more screen's worth of queued
    /// posts below it (not before the first screen is there): the workbench grows a screen at a time, as it is
    /// read. The end is worked out from the cards (see WorkbenchBoard.contentHeight), which have it as soon as they
    /// are placed, so the screen just added is not asked for again.
    fileprivate func loadIfNearEnd() {
        guard filledOnce, !board.queue.isEmpty, room.height > 0 else { return }
        let end = board.contentHeight(width: room.width) + Self.margin * 2
        guard end - visibleBottom < room.height / 3 else { return }
        board.fill(width: room.width, until: end - Self.margin * 2 + WorkbenchBoard.gap + room.height)
    }
}

/// Lays out each queued post not measured yet as a card, out of sight, for the height it needs: the workbench
/// works out ahead how many fit on screen.
private struct PostMeasure: View {
    @ObservedObject var board: WorkbenchBoard

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(board.queue.filter { board.heights[$0.id] == nil }) { post in
                WorkbenchCard(post: post)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { board.measured(post.id, height: $0) }
            }
        }
        .frame(width: WorkbenchCard.width, height: 1, alignment: .topLeading)
        .hidden()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The backdrop's colour, solid behind the stats bar and fading out below it.
private struct TopFade: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let base = colorScheme == .dark ? Color(red: 0.067, green: 0.071, blue: 0.082)
                                        : Color(red: 0.941, green: 0.945, blue: 0.957)
        LinearGradient(stops: [.init(color: base, location: 0), .init(color: base.opacity(0.92), location: 0.6),
                               .init(color: base.opacity(0), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .padding(.bottom, -24)
            .allowsHitTesting(false)
    }
}

/// The workbench's backdrop: the colour the app's own tabs share (see RelationsView), a faint blue from the top,
/// and a grid of dots.
private struct DottedBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        Canvas { context, size in
            let step: CGFloat = 24, radius: CGFloat = 1.1
            var dots = Path()
            var y = step / 2
            while y < size.height {
                var x = step / 2
                while x < size.width {
                    dots.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                    x += step
                }
                y += step
            }
            context.fill(dots, with: .color(Color(white: dark ? 1 : 0, opacity: dark ? 0.12 : 0.14)))
        }
        .background {
            ZStack {
                dark ? Color(red: 0.067, green: 0.071, blue: 0.082) : Color(red: 0.941, green: 0.945, blue: 0.957)
                LinearGradient(colors: [Color.blue.opacity(dark ? 0.07 : 0.05), .clear], startPoint: .top, endPoint: .center)
            }
        }
    }
}
