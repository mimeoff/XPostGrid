import SwiftUI

/// The queue along the bottom of the workbench: posts sent from the timeline, on no background of their own.
///
/// Folded, the cards are a pile dealt from left to right, the first one included: each one lies on the one before,
/// turned the same way (its left edge toward the viewer, its right edge going away), so a strip of each shows at
/// its left, with the author's picture and name. The card under the pointer is drawn out
/// of the pile: it turns flat, comes to the top and lifts a little, and the cards after it move aside. Spread, every card lies flat in a row that scrolls. Both are the same layout at different
/// openness, so switching unfolds the deck in one motion.
struct QueueTray: View {
    @Binding var posts: [QueuedPost]
    @AppStorage("workbenchQueueSpread") private var spread = false
    @State private var hovered: Int?

    /// How far a card in the deck turns away.
    private static let turn: Double = 58
    /// rotation3DEffect's perspective: SwiftUI puts the eye max(width, height) / perspective from the card.
    private static let perspective: CGFloat = 0.45
    /// How much of each card in the pile shows before the next one covers it: its author's picture and name.
    private static let strip: CGFloat = 72
    private static let spacing: CGFloat = 12
    /// Room above and below the cards for their near edges, which perspective makes taller, and the lift.
    private static let depth: CGFloat = 26

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if posts.isEmpty {
                empty
            } else {
                ViewThatFits(in: .horizontal) {
                    deck
                    ScrollView(.horizontal, showsIndicators: false) { deck }
                        .scrollClipDisabled()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(response: 0.45, dampingFraction: 0.82), value: spread)
        .animation(.spring(response: 0.45, dampingFraction: 0.82), value: posts)
    }

    // MARK: The deck

    /// How open each card is: 1 flat, 0 turned as in the pile.
    private func openness(_ index: Int) -> Double {
        spread || index == hovered ? 1 : 0
    }

    private func angle(_ index: Int) -> Double { Self.turn * (1 - openness(index)) }

    /// A turned card's half widths as seen: the left half, turned toward the eye, grows; the right half, turned
    /// away, shrinks (the turned half width, scaled by eye distance over its distance).
    private static func halves(turn: Double) -> (left: CGFloat, right: CGFloat) {
        let half = QueueCard.width / 2
        let eye = max(QueueCard.width, QueueCard.height) / perspective
        let radians = turn * .pi / 180
        let across = half * cos(radians), toward = half * sin(radians)
        return (across * eye / (eye - toward), across * eye / (eye + toward))
    }

    /// Each card's left edge and centre as seen, and the deck's width. After a flat card the next one starts past
    /// it; after a turned one, a strip further on.
    private var layout: (lefts: [CGFloat], centers: [CGFloat], rights: [CGFloat], width: CGFloat) {
        var lefts: [CGFloat] = [], centers: [CGFloat] = [], rights: [CGFloat] = []
        var x: CGFloat = 0
        for index in posts.indices {
            let (left, right) = Self.halves(turn: angle(index))
            lefts.append(x)
            centers.append(x + left)
            rights.append(x + left + right)
            let open = CGFloat(openness(index))
            x += Self.strip + (QueueCard.width + Self.spacing - Self.strip) * open
        }
        return (lefts, centers, rights, rights.max() ?? 0)
    }

    /// Bottom to top: each card of the pile lies on the one before it, and the card drawn out lies on them all.
    private func depthOrder(_ index: Int) -> Double {
        index == hovered ? Double(posts.count + 1) : Double(index)
    }

    private var deck: some View {
        let (lefts, centers, rights, width) = layout
        return ZStack(alignment: .topLeading) {
            ForEach(Array(posts.enumerated()), id: \.element.id) { index, post in
                let turn = angle(index)
                let drawn = index == hovered && !spread
                QueueCard(post: post, removable: index == hovered) {
                    posts.removeAll { $0.id == post.id }
                }
                .overlay {
                    // Turned away from the light, and lower in the pile, a card is darker.
                    RoundedRectangle(cornerRadius: CardArt.radius, style: .continuous)
                        .fill(Color.black.opacity(sin(turn * .pi / 180) * 0.25
                                                  + (turn > 1 ? min(Double(posts.count - 1 - index), 6) * 0.03 : 0)))
                        .allowsHitTesting(false)
                }
                .rotation3DEffect(.degrees(turn), axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: Self.perspective)
                .shadow(color: .black.opacity(drawn ? 0.35 : 0), radius: 18, y: 10)
                .position(x: centers[index], y: Self.depth + QueueCard.height / 2 - (drawn ? 10 : 0))
                .zIndex(depthOrder(index))
                .contextMenu {
                    Button(L("移出队列", "Remove from Queue"), systemImage: "xmark") {
                        posts.removeAll { $0.id == post.id }
                    }
                }
            }
        }
        .frame(width: max(width, 1), height: QueueCard.height + Self.depth * 2, alignment: .topLeading)
        .contentShape(.rect)
        .onContinuousHover(coordinateSpace: .local) { phase in
            var index: Int?
            if case .active(let point) = phase {
                // The card on top where the pointer is, as the cards lie now.
                index = posts.indices.sorted { depthOrder($0) > depthOrder($1) }
                    .first { lefts[$0] <= point.x && point.x <= rights[$0] }
            }
            guard index != hovered else { return }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { hovered = index }
        }
    }

    // MARK: Around it

    /// The queue's name and size, on a capsule of glass that folds and spreads the cards.
    private var header: some View {
        Button {
            spread.toggle()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "square.stack.3d.forward.dottedline")
                    .foregroundStyle(.secondary)
                Text(L("队列", "Queue"))
                    .font(.callout.weight(.semibold))
                Text("\(posts.count)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.tint.opacity(0.2), in: .capsule)
                    .foregroundStyle(.tint)
                Image(systemName: spread ? "arrow.right.and.line.vertical.and.arrow.left"
                                         : "arrow.left.and.line.vertical.and.arrow.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .help(spread ? L("折叠队列", "Fold the Queue") : L("展开队列", "Spread the Queue"))
    }

    private var empty: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray")
            Text(L("队列是空的：从时间线发送到工作台的帖子会排在这里", "The queue is empty: posts sent to the workbench from the timeline wait here"))
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.leading, 4)
        .frame(height: 30)
    }
}

