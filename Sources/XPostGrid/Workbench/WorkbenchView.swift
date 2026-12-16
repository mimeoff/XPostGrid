import SwiftUI

/// The workbench, shown over X's home page from the sidebar. Along the bottom, two queues (QueuePile): the home
/// timeline's posts and the notifications; above them, the desk, a masonry of posts dealt in from the queue one at a time while
/// there is room in view or just below it (when it opens, and as it is scrolled); in the window toolbar, what the posts
/// seen add up to (WorkbenchToolbarSummary).
///
/// Only the cards near what is in view are drawn (a screen above it to a screen below): the board keeps where every
/// card stands, so the rest take no views, no laying out and no pictures, however many there are.
struct WorkbenchView: View {
    @ObservedObject var board: WorkbenchBoard
    /// For the cards' buttons (see ActionBar).
    let model: ReaderModel
    /// Asks for more of the home timeline (true) while the queue runs low, or stops asking (false).
    var needsMore: (Bool) -> Void = { _ in }
    /// The queue keeps at least this many posts waiting while the workbench is open.
    private static let lowWater = 12

    /// The coordinate space the queue's cards and the desk are measured in, for the flights between them.
    static let space = "workbench"

    /// A post on its way from the queue to its place on the desk, in the workbench's coordinate space.
    struct Flight: Identifiable {
        let post: QueuedPost
        let from: CGRect
        let to: CGRect
        var id: String { post.id }
    }

    /// Where the queue's cards and the desk stand, noted as they move (not shown, so not observed).
    private final class Frames {
        var queue: [String: CGRect] = [:]
        var desk: CGRect = .zero
    }

    @State private var frames = Frames()
    @State private var flights: [Flight] = []

    /// The room the cards have on screen: the desk's width and height, the margins left out.
    @State private var room: CGSize = .zero
    /// Once the queued posts have been measured (their heights), and cards can be dealt.
    @State private var ready = false
    @State private var dealing = false
    /// How far down the content the top and the bottom of what is in view are.
    @State private var visibleTop: CGFloat = 0
    @State private var visibleBottom: CGFloat = 0
    @State private var position = ScrollPosition()
    /// The scroll view's own offset, which `position` scrolls to: visibleTop less the content's insets.
    @State private var offset: CGFloat = 0
    /// The home timeline's tabs, kept here from the model (which the view does not observe as a whole).
    @State private var sources: [Topic] = []
    /// Whether the page has shown no posts of the home timeline (feed.visible false), and whether that has lasted
    /// long enough to say the posts could not be read rather than that they are loading.
    @State private var feedHidden = true
    @State private var unreadable = false

    private static let margin: CGFloat = 24

    var body: some View {
        // The bar along the top, the desk, and the queue along the bottom, in the middle; the queue lies on the same
        // ground as the desk, with no ground of its own, and the desk ends above it.
        VStack(spacing: 0) {
            desk
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames.desk = $0 }
            queues
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
        }
        // The posts on their way from the queue to the desk, over both.
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(flights) { flight in
                    FlightView(flight: flight, model: model) {
                        flights.removeAll { $0.id == flight.id }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
        }
        .coordinateSpace(.named(Self.space))
        .background { DottedBackdrop(scrolled: visibleTop).ignoresSafeArea() }
        .background(PostMeasure(board: board, model: model))
        .task(id: room) {
            // Once the window has stopped laying itself out (its size settles over the first moments).
            guard room.width > 0, room.height > 0 else { return }
            if !ready {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                await goBackToWhereRead()
                ready = true
            }
            deal()
        }
        // Posts coming in from the timeline, and measured, may be dealt at once.
        .onChange(of: board.queue.count) { deal() }
        .onChange(of: board.heights.count) { deal() }
        .onChange(of: board.queue.count < Self.lowWater, initial: true) { _, low in needsMore(low) }
        .onDisappear { needsMore(false) }
        .task { await model.workbenchNotices() }
        .onReceive(model.relations.$revision) { _ in model.refreshWorkbenchTies() }
        .onReceive(model.$topics.combineLatest(model.$currentPath).receive(on: RunLoop.main)
            .map { _ in model.timelineSources }.removeDuplicates()) { sources = $0 }
        .overlay {
            if board.cards.isEmpty && board.queue.isEmpty {
                VStack(spacing: 10) {
                    if unreadable {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                        Text(L("没能从 X 页面读到帖子", "Couldn't read posts from X's page"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text(L("X 可能改了网页，可以点「刷新」重试", "X may have changed its page; click Refresh to try again"))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ProgressView().controlSize(.small)
                        Text(L("正在从首页时间线载入帖子…", "Loading posts from the home timeline…"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .onReceive(model.$feed.map(\.visible).removeDuplicates().receive(on: RunLoop.main)) { feedHidden = !$0 }
        // Ten seconds without posts from the page: the page has not found any on X's, rather than still loading.
        .task(id: feedHidden) {
            unreadable = false
            guard feedHidden else { return }
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled, feedHidden { unreadable = true }
        }
        // A card put on the desk from the queue may leave the next place in view: the next comes in.
        .onChange(of: board.cards.count) { deal() }
    }

    /// Along the bottom, two queues meeting in the middle, where each one's next out stands: at the left the home
    /// timeline's posts, coming in at the left and flying up onto the desk; at the right the notifications, coming
    /// in at the right and opened (in the detail window) when taken.
    private var queues: some View {
        HStack(alignment: .bottom, spacing: 16) {
            QueuePile(title: L("时间线", "Timeline"), symbol: "house", items: board.queue, flow: .toRight,
                      nextLabel: L("下一张会发到信息流", "Next onto the desk"),
                      takeHelp: L("放上信息流", "Put on the desk"),
                      face: { QueueCard(post: $0) },
                      take: { send($0.id) },
                      drop: { post in withAnimation(.smooth(duration: 0.25)) { board.discard(post.id) } },
                      report: { frames.queue[$0] = $1 },
                      sources: sources,
                      chooseSource: { model.selectTimelineSource($0) })
            QueuePile(title: L("通知", "Notifications"), symbol: "bell", items: board.notices, flow: .toLeft,
                      nextLabel: L("最早的一条通知", "The oldest notification"),
                      takeHelp: L("回复、关注：单击查看详情；其他：单击关闭，双击查看详情",
                                  "A reply or follow: click to see it; others: click to close, double-click to see"),
                      face: { NoticeQueueCard(notice: $0, opened: board.openedNotices.contains($0.id)) },
                      // A reply, mention or follow opens at a click; another notification closes at a click, opens at a
                      // double click.
                      take: { notice in
                          if notice.opensOnClick { model.openWorkbenchNotice(notice) }
                          else { withAnimation(.smooth(duration: 0.25)) { board.discardNotice(notice.id) } }
                      },
                      drop: { notice in withAnimation(.smooth(duration: 0.25)) { board.discardNotice(notice.id) } },
                      open: { model.openWorkbenchNotice($0) },
                      opensAtClick: \.opensOnClick)
        }
    }

    private var desk: some View {
        ScrollView(.vertical) {
            ZStack(alignment: .topLeading) {
                ForEach(board.cards(from: visibleTop - Self.margin - room.height,
                                    to: visibleBottom - Self.margin + room.height)) { card in
                    PlacedCardView(card: card, model: model, landing: flights.contains { $0.id == card.id })
                }
            }
            // As wide as the desk (the board centres its columns in it), as tall as the cards stand.
            .frame(maxWidth: .infinity, minHeight: board.contentHeight, maxHeight: board.contentHeight, alignment: .topLeading)
            .padding(Self.margin)
        }
        .scrollPosition($position)
        .scrollIndicators(.never)
        // The cards fade out at the desk's top and bottom edges rather than being cut off.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 18)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
            }
        }
        .onScrollGeometryChange(for: CGSize.self) { geometry in
            CGSize(width: geometry.containerSize.width - Self.margin * 2, height: geometry.containerSize.height - Self.margin * 2)
        } action: { _, size in
            room = size
            board.setWidth(size.width)
        }
        // The scroll view's own width as well: its scroll geometry is not always told of a resize (the window
        // growing as the app opens left the desk laid out for a narrower one, its columns to the left).
        .onGeometryChange(for: CGFloat.self) { $0.size.width - Self.margin * 2 } action: { width in
            board.setWidth(width)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in offset = y }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.visibleRect.minY + geometry.contentInsets.top
        } action: { _, top in
            visibleTop = top
            board.markSeen(above: top - Self.margin)
            board.noteScroll(top: top - Self.margin)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.visibleRect.maxY - geometry.contentInsets.bottom
        } action: { _, bottom in
            // Only on the way down: the bounce back from the end (or a scroll up) asks for nothing.
            let down = bottom > visibleBottom
            visibleBottom = bottom
            if down { deal() }
        }
    }
}

extension WorkbenchView {
    /// Deals queued posts onto the desk one at a time, a moment apart, as long as the place the next card goes is
    /// in view or within a quarter screen below it. One run at a time.
    fileprivate func deal() {
        guard ready, !dealing else { return }
        dealing = true
        Task {
            while needsCard, send(nil) {
                try? await Task.sleep(for: .milliseconds(120))
            }
            dealing = false
        }
    }

    /// Takes a post out of the queue onto the desk (the given one, or else the next), flying it from where it stood
    /// in the queue to its place, when both are in view. Returns whether there was one.
    @discardableResult
    fileprivate func send(_ id: String?) -> Bool {
        guard let id = id ?? board.nextID else { return false }
        let from = frames.queue[id]
        board.placeNow(id)
        guard let card = board.cards.last, card.id == id else { return false }
        let desk = frames.desk
        let to = CGRect(x: desk.minX + Self.margin + card.frame.minX,
                        y: desk.minY + Self.margin + card.frame.minY - visibleTop,
                        width: card.frame.width, height: card.frame.height)
        // A place below what is in view is simply taken.
        if let from, from.width > 0, to.minY < desk.maxY {
            flights.append(Flight(post: card.post, from: from, to: to))
        }
        return true
    }

    /// Scrolls the desk to where it was read to (when it was last open, or when the app last quit), the cards laid
    /// out at this width. The scroll view's offset differs from visibleTop by the content's insets and margin, as
    /// they stand now.
    fileprivate func goBackToWhereRead() async {
        defer { board.restored() }
        guard let top = board.readTop, top > 0 else { return }
        let inset = (visibleTop - Self.margin) - offset
        let target = min(top - inset, max(0, Self.margin * 2 + board.contentHeight - room.height))
        position.scrollTo(y: target)
        try? await Task.sleep(for: .milliseconds(50))
    }

    private var needsCard: Bool {
        guard board.nextID != nil, room.height > 0 else { return false }
        return Self.margin + board.nextTop < visibleBottom + room.height / 4
    }
}

/// One card on the desk, at its place. A card dealt a moment ago grows in; one coming back near what is in view as
/// the desk scrolls is simply there.
private struct PlacedCardView: View {
    let card: WorkbenchBoard.Card
    let model: ReaderModel
    /// Its post is still on its way from the queue: the card shows once it lands.
    var landing = false

    var body: some View {
        WorkbenchCard(post: card.post, model: model, height: card.frame.height)
            // Links in the text (mentions, hashtags, addresses) open as the timeline's do.
            .environment(\.openURL, OpenURLAction { url in
                model.open(url)
                return .handled
            })
            .opacity(landing ? 0 : 1)
            .offset(x: card.frame.minX, y: card.frame.minY)
            .transition(landing ? .identity : Date.now.timeIntervalSince(card.placed) < 0.3
                            ? .scale(scale: 0.85).combined(with: .opacity) : .identity)
 
    }
}

/// A post flying from the queue to its place on the desk: the queue's small card grows and fades into the desk's
/// card as it goes, and the desk's own card takes over once it has landed.
private struct FlightView: View {
    let flight: WorkbenchView.Flight
    let model: ReaderModel
    let landed: () -> Void
    @State private var there = false

    var body: some View {
        let from = flight.from, to = flight.to
        let at = there ? to : from
        ZStack(alignment: .topLeading) {
            QueueCard(post: flight.post)
                .background { QueueSurface() }
                .frame(width: at.width, height: there ? to.height : from.height)
                .opacity(there ? 0 : 1)
                .position(x: at.midX, y: at.midY)
            WorkbenchCard(post: flight.post, model: model, height: to.height)
                .scaleEffect(there ? 1 : from.width / max(to.width, 1))
                .opacity(there ? 1 : 0)
                .position(x: at.midX, y: at.midY)
        }
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { there = true }
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                landed()
            }
        }
    }
}

/// Lays out each post not measured yet (one waiting, or one on the desk whose content changed, such as a translation
/// shown in the original) as a card, out of sight, for the height it needs: the desk places cards by their heights.
private struct PostMeasure: View {
    @ObservedObject var board: WorkbenchBoard
    let model: ReaderModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(board.unmeasured) { post in
                WorkbenchCard(post: post, model: model)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { board.measured(post.id, height: $0) }
            }
        }
        .frame(width: WorkbenchCard.width, height: 1, alignment: .topLeading)
        // Measured only: the pictures' places have their shapes already, so none is fetched here.
        .environment(\.loadsImages, false)
        .hidden()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The workbench's backdrop, a surface the cards lie on: the colour the app's own tabs share (see RelationsView),
/// a soft light from the top behind the stats bar, edges a little darker, and a grid of dots that scrolls with the
/// cards (`scrolled`, how far down the content the top of what is in view is). The dots are one small tile, drawn
/// once and repeated by the GPU, so the backdrop costs the same at any window size and scroll.
private struct DottedBackdrop: View {
    var scrolled: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme

    static let step: CGFloat = 24

    var body: some View {
        let dark = colorScheme == .dark
        let step = Self.step
        ZStack {
            dark ? Color(red: 0.063, green: 0.067, blue: 0.078) : Color(red: 0.937, green: 0.941, blue: 0.953)
            // The light from the top, a little blue, where the stats bar is.
            RadialGradient(colors: [Color(red: 0.35, green: 0.5, blue: 1).opacity(dark ? 0.13 : 0.09), .clear],
                           center: .top, startRadius: 0, endRadius: 700)
                .scaleEffect(x: 1.8, y: 1, anchor: .top)
            // The dots, one tile repeated, moved with the scroll (within one step: the grid looks the same a step on).
            GeometryReader { proxy in
                Image(nsImage: Self.tile(dark: dark))
                    .resizable(resizingMode: .tile)
                    .frame(width: proxy.size.width, height: proxy.size.height + step)
                    .offset(y: -scrolled.truncatingRemainder(dividingBy: step) - (scrolled < 0 ? step : 0))
            }
            .clipped()
            // Edges a little darker, so the middle, where the cards are read, stands forward.
            RadialGradient(colors: [.clear, .black.opacity(dark ? 0.32 : 0.06)], center: .center,
                           startRadius: 300, endRadius: 1300)
        }
        .drawingGroup()
        .allowsHitTesting(false)
    }

    private static let darkTile = makeTile(white: 1, opacity: 0.11)
    private static let lightTile = makeTile(white: 0, opacity: 0.13)

    static func tile(dark: Bool) -> NSImage { dark ? darkTile : lightTile }

    /// One step of the grid with its dot in the middle, drawn at the screen's scale when shown.
    private static func makeTile(white: CGFloat, opacity: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: step, height: step), flipped: false) { rect in
            let radius: CGFloat = 1.1
            NSColor(white: white, alpha: opacity).setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.midX - radius, y: rect.midY - radius,
                                        width: radius * 2, height: radius * 2)).fill()
            return true
        }
    }
}

