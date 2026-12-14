import SwiftUI

/// The workbench, shown over X's home page from the sidebar: where posts sent from the timeline are dealt with. Down
/// the right, the inbox of posts waiting (InboxColumn); in the middle, the desk, a masonry of the posts being read,
/// dealt in from the inbox one at a time while there is room in view or just below it (when it opens, and as it is
/// scrolled); along the top, in the title bar's band, how far they have been dealt with (WorkbenchHeader). Under the
/// pointer a card offers what can become of it: kept, later (back to the inbox's end), opened in X, or done; each
/// takes it off the desk, and the next comes in.
///
/// Only the cards near what is in view are drawn (a screen above it to a screen below): the board keeps where every
/// card stands, so the rest take no views, no laying out and no pictures, however many there are.
struct WorkbenchView: View {
    var openPost: (String) -> Void = { _ in }
    /// Whether the window's buttons sit over the workbench's top left corner (the sidebar is hidden).
    var windowButtonsOver = true

    static let headerHeight: CGFloat = 52

    @StateObject private var board = WorkbenchBoard()
    /// The room the cards have on screen: the desk's width and height, the margins left out.
    @State private var room: CGSize = .zero
    /// Once the queued posts have been measured (their heights), and cards can be dealt.
    @State private var ready = false
    @State private var dealing = false
    /// How far down the content the top and the bottom of what is in view are.
    @State private var visibleTop: CGFloat = 0
    @State private var visibleBottom: CGFloat = 0

    private static let margin: CGFloat = 24

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                WorkbenchHeader(board: board)
                    .padding(.leading, windowButtonsOver ? 84 : 24)
                    .padding(.trailing, 20)
                    .frame(height: Self.headerHeight)
                desk
            }
            .background { DottedBackdrop(scrolled: visibleTop).ignoresSafeArea() }
            Rectangle().fill(.separator).frame(width: 1).ignoresSafeArea()
            InboxColumn(board: board)
                .background { InboxBackdrop().ignoresSafeArea() }
        }
        .ignoresSafeArea(edges: .top)
        .background(PostMeasure(board: board))
        .task(id: room) {
            // Once the window has stopped laying itself out (its size settles over the first moments), and once the
            // queued posts have been measured.
            guard room.width > 0, room.height > 0 else { return }
            if !ready {
                try? await Task.sleep(for: .milliseconds(300))
                for _ in 0..<20 where !board.queueMeasured {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                guard !Task.isCancelled else { return }
                ready = true
            }
            deal()
        }
        // A card dealt with leaves room: the next comes in.
        .onChange(of: board.cards.count) { deal() }
    }

    private var desk: some View {
        ScrollView(.vertical) {
            ZStack(alignment: .topLeading) {
                ForEach(board.cards(from: visibleTop - Self.margin - room.height,
                                    to: visibleBottom - Self.margin + room.height)) { card in
                    PlacedCardView(board: board, card: card, openPost: openPost)
                }
            }
            // As wide as the desk (the board centres its columns in it), as tall as the cards stand.
            .frame(maxWidth: .infinity, minHeight: board.contentHeight, maxHeight: board.contentHeight, alignment: .topLeading)
            .padding(Self.margin)
        }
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
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.visibleRect.minY + geometry.contentInsets.top
        } action: { _, top in
            visibleTop = top
            board.markSeen(above: top - Self.margin)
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
            while needsCard, board.placeNext() {
                try? await Task.sleep(for: .milliseconds(90))
            }
            dealing = false
        }
    }

    private var needsCard: Bool {
        guard !board.queue.isEmpty, room.height > 0 else { return false }
        return Self.margin + board.nextTop < visibleBottom + room.height / 4
    }
}

/// One card on the desk, at its place. Under the pointer it offers what can become of it, along its top right:
/// kept, later, opened in X, done. A card dealt a moment ago grows in; one coming back near what is in view as the
/// desk scrolls is simply there; one dealt with shrinks away.
private struct PlacedCardView: View {
    @ObservedObject var board: WorkbenchBoard
    let card: WorkbenchBoard.Card
    let openPost: (String) -> Void
    @State private var hovered = false

    var body: some View {
        WorkbenchCard(post: card.post, height: card.frame.height)
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(hovered ? 0.55 : 0), lineWidth: 1.5)
            }
            .overlay(alignment: .topTrailing) {
                if hovered {
                    actions
                        .padding(10)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .topTrailing)))
                }
            }
            .onHover { hovered = $0 }
            .animation(.smooth(duration: 0.15), value: hovered)
            .contextMenu {
                Button(L("收藏", "Keep"), systemImage: "star") { resolve(.kept) }
                Button(L("稍后再看", "Later"), systemImage: "clock") { resolve(.later) }
                Button(L("在 X 打开", "Open in X"), systemImage: "arrow.up.right") { openPost(card.post.id) }
                Divider()
                Button(L("完成", "Done"), systemImage: "checkmark") { resolve(.done) }
            }
            .offset(x: card.frame.minX, y: card.frame.minY)
            .transition(.asymmetric(
                insertion: Date.now.timeIntervalSince(card.placed) < 0.3
                    ? .scale(scale: 0.85).combined(with: .opacity) : .identity,
                removal: .scale(scale: 0.9).combined(with: .opacity)))
    }

    private var actions: some View {
        HStack(spacing: 2) {
            action("star", L("收藏", "Keep"), tint: .yellow) { resolve(.kept) }
            action("clock", L("稍后再看：放回收件箱末尾", "Later: back to the inbox's end"), tint: .orange) { resolve(.later) }
            action("arrow.up.right", L("在 X 打开", "Open in X"), tint: .accentColor) { openPost(card.post.id) }
            action("checkmark", L("完成", "Done"), tint: .green) { resolve(.done) }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
    }

    private func action(_ symbol: String, _ name: String, tint: Color, perform: @escaping () -> Void) -> some View {
        CardActionButton(symbol: symbol, name: name, tint: tint, perform: perform)
    }

    private func resolve(_ outcome: WorkbenchBoard.Outcome) {
        withAnimation(.smooth(duration: 0.35)) { board.resolve(card.id, as: outcome) }
    }
}

private struct CardActionButton: View {
    let symbol: String
    let name: String
    let tint: Color
    let perform: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hovered ? tint : Color.primary)
                .frame(width: 28, height: 26)
                .background(Color.primary.opacity(hovered ? 0.1 : 0), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(name)
    }
}

/// The inbox's ground: a shade apart from the desk's.
private struct InboxBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        colorScheme == .dark ? Color(red: 0.082, green: 0.086, blue: 0.098) : Color(red: 0.965, green: 0.969, blue: 0.976)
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
