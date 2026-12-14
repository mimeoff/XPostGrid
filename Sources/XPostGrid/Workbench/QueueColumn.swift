import SwiftUI

/// The workbench's queue, down its right side: the posts sent from the timeline still waiting, in the order they
/// will be dealt onto the desk, the first at the top.
///
/// The first, the next to be dealt, lies flat at the top, whole, under "Next". Folded, the rest are a pile dealt from
/// the top down: each lies on the one before, tipped back the same way (its
/// top edge toward the viewer, its bottom edge going away), so a strip of each shows along its top, with the
/// author's picture and name. The card under the pointer is drawn out of the pile: it lies flat, comes to the top and
/// moves out a little, and the cards after it move down. Spread, every card lies flat in a list. Both are the same
/// layout at different openness, so switching unfolds the pile in one motion. Clicking a card puts it on the desk
/// at once; under the pointer it can also be dropped.
struct QueueColumn: View {
    @ObservedObject var board: WorkbenchBoard
    @State private var spread = false
    @State private var hovered: Int?

    static let width: CGFloat = 280
    /// How far a card in the pile tips back.
    private static let turn: Double = 56
    /// rotation3DEffect's perspective: SwiftUI puts the eye max(width, height) / perspective from the card.
    private static let perspective: CGFloat = 0.45
    /// How much of each card in the pile shows before the next one covers it: its author's picture and name.
    private static let strip: CGFloat = 30
    private static let spacing: CGFloat = 8
    /// Room on either side for the near edges, which perspective makes wider, and the card drawn out.
    private static let inset: CGFloat = 18
    /// Room above and below the cards.
    private static let depth: CGFloat = 12
    private static var cardWidth: CGFloat { width - inset * 2 }

    private var posts: [QueuedPost] { board.queue }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .frame(height: WorkbenchView.headerHeight)
            if posts.isEmpty {
                empty
            } else {
                ScrollView(.vertical) { deck }
                    .scrollIndicators(.never)
            }
        }
        .frame(width: Self.width)
        .animation(.spring(response: 0.45, dampingFraction: 0.82), value: spread)
        .animation(.spring(response: 0.45, dampingFraction: 0.82), value: posts.map(\.id))
    }

    // MARK: The pile

    /// Room above the first card for its caption, and between it and the pile.
    private static let caption: CGFloat = 20
    private static let afterFirst: CGFloat = 10

    /// How open each card is: 1 flat, 0 tipped back as in the pile. The first always lies flat.
    private func openness(_ index: Int) -> Double {
        spread || index == hovered || index == 0 ? 1 : 0
    }

    private func angle(_ index: Int) -> Double { Self.turn * (1 - openness(index)) }

    /// A tipped card's half heights as seen: the top half, tipped toward the eye, grows; the bottom half, tipped
    /// away, shrinks (the tipped half height, scaled by eye distance over its distance).
    private static func halves(turn: Double) -> (top: CGFloat, bottom: CGFloat) {
        let half = QueueCard.height / 2
        let eye = max(cardWidth, QueueCard.height) / perspective
        let radians = turn * .pi / 180
        let across = half * cos(radians), toward = half * sin(radians)
        return (across * eye / (eye - toward), across * eye / (eye + toward))
    }

    /// Each card's top edge and centre as seen, and the pile's height. After a flat card the next one starts below
    /// it; after a tipped one, a strip further down.
    private var layout: (tops: [CGFloat], centers: [CGFloat], bottoms: [CGFloat], height: CGFloat) {
        var tops: [CGFloat] = [], centers: [CGFloat] = [], bottoms: [CGFloat] = []
        var y: CGFloat = Self.caption
        for index in posts.indices {
            let (top, bottom) = Self.halves(turn: angle(index))
            tops.append(y)
            centers.append(y + top)
            bottoms.append(y + top + bottom)
            let open = CGFloat(openness(index))
            y += Self.strip + (QueueCard.height + Self.spacing - Self.strip) * open
            if index == 0 { y += Self.afterFirst }
        }
        return (tops, centers, bottoms, bottoms.max() ?? 0)
    }

    /// Bottom to top: each card of the pile lies on the one before it, and the card drawn out lies on them all.
    private func depthOrder(_ index: Int) -> Double {
        index == hovered ? Double(posts.count + 1) : Double(index)
    }

    private var deck: some View {
        let (tops, centers, bottoms, height) = layout
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.turn.down.left")
                Text(L("下一张", "Next"))
                Spacer()
                if posts.count > 1 {
                    Text(L("之后 \(posts.count - 1) 张", "\(posts.count - 1) after"))
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Self.inset + 4)
            .frame(width: Self.width, height: Self.caption - 4, alignment: .leading)
            .offset(y: Self.depth - 4)
            ForEach(Array(posts.enumerated()), id: \.element.id) { index, post in
                let turn = angle(index)
                let drawn = index == hovered && !spread && index != 0
                QueueCard(post: post)
                    .background { CardSurface() }
                    .overlay {
                        // Tipped away from the light, and lower in the pile, a card is darker.
                        RoundedRectangle(cornerRadius: CardArt.radius, style: .continuous)
                            .fill(Color.black.opacity(sin(turn * .pi / 180) * 0.22
                                                      + (turn > 1 ? min(Double(index), 6) * 0.02 : 0)))
                            .allowsHitTesting(false)
                    }
                    .overlay {
                        // The next to be dealt onto the desk.
                        if index == 0 {
                            RoundedRectangle(cornerRadius: CardArt.radius, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if index == hovered {
                            Button {
                                withAnimation(.smooth(duration: 0.25)) { board.discard(post.id) }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.bold))
                                    .frame(width: 18, height: 18)
                                    .background(.regularMaterial, in: .circle)
                            }
                            .buttonStyle(.plain)
                            .offset(x: 6, y: -6)
                            .help(L("移出队列", "Remove from Queue"))
                            .transition(.opacity)
                        }
                    }
                    .frame(width: Self.cardWidth)
                    .rotation3DEffect(.degrees(-turn), axis: (x: 1, y: 0, z: 0), anchor: .center,
                                      perspective: Self.perspective)
                    .shadow(color: .black.opacity(drawn ? 0.35 : 0), radius: 16, y: 8)
                    .position(x: Self.width / 2 - (drawn ? 8 : 0), y: Self.depth + centers[index])
                    .zIndex(depthOrder(index))
                    .contextMenu {
                        Button(L("放上桌面", "Put on the Desk"), systemImage: "arrow.left") { place(post) }
                        Button(L("移出队列", "Remove from Queue"), systemImage: "xmark") {
                            withAnimation(.smooth(duration: 0.25)) { board.discard(post.id) }
                        }
                    }
                    .help(index == 0 ? L("下一张会发到桌面；点击立即放上桌面", "Next onto the desk; click to put it there now")
                                     : L("点击放上桌面", "Click to put it on the desk"))
            }
        }
        .frame(width: Self.width, height: max(height, 1) + Self.depth * 2, alignment: .topLeading)
        .contentShape(.rect)
        .onContinuousHover(coordinateSpace: .local) { phase in
            var index: Int?
            if case .active(let point) = phase {
                // The card on top where the pointer is, as the cards lie now.
                let y = point.y - Self.depth
                index = posts.indices.sorted { depthOrder($0) > depthOrder($1) }
                    .first { tops[$0] <= y && y <= bottoms[$0] }
            }
            guard index != hovered else { return }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { hovered = index }
        }
        .onTapGesture {
            if let hovered, posts.indices.contains(hovered) { place(posts[hovered]) }
        }
    }

    private func place(_ post: QueuedPost) {
        hovered = nil
        withAnimation(.smooth(duration: 0.3)) { board.placeNow(post.id) }
    }

    // MARK: Around it

    /// The queue's name and size, on a capsule of glass that folds and spreads the pile.
    private var header: some View {
        HStack {
            Button {
                spread.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "square.stack.3d.down.forward")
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
                        .contentTransition(.numericText())
                    Image(systemName: spread ? "arrow.down.and.line.horizontal.and.arrow.up"
                                             : "arrow.up.and.line.horizontal.and.arrow.down")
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
            Spacer()
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(L("队列是空的", "The queue is empty"))
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(L("从时间线发送到工作台的帖子会排在这里", "Posts sent to the workbench from the timeline wait here"))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
