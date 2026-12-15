import SwiftUI

/// A queue drawn as a pile of cards in a row, items coming in at one end and going out at the other: `flow` is the
/// way they go. The item at the out end, the next out, lies flat and whole, marked; behind it, toward the in end,
/// the others are a pile, each turned the same way (its edge toward the in end nearer the viewer) and covered by the
/// one before it but for a strip at that edge, so the cards' faces put what tells them apart there (see QueueCard,
/// NoticeQueueCard). Items beyond what fits are counted at the in end, beside the queue's name.
///
/// The card under the pointer is drawn out of the pile: it turns flat, comes to the top and lifts a little, and the
/// cards beside it move aside. A click takes it (`take`); it can also be dropped (`drop`).
struct QueuePile<Item: Identifiable, Face: View>: View where Item.ID == String {
    enum Flow { case toRight, toLeft }

    let title: String
    let symbol: String
    let items: [Item]
    let flow: Flow
    /// What the next out is called, and what a click on a card does, in words.
    let nextLabel: String
    let takeHelp: String
    let face: (Item) -> Face
    let take: (Item) -> Void
    let drop: (Item) -> Void
    /// What a double click on a card does, if anything: a single click on one it differs for then waits a moment to
    /// tell them apart (see `opensAtClick`).
    var open: ((Item) -> Void)?
    /// The cards a single click opens just as a double click does (a reply, a follow): taken at once, not waited on.
    var opensAtClick: ((Item) -> Bool)?
    /// Notes where each card shown stands, in the workbench's coordinate space.
    var report: ((String, CGRect) -> Void)?
    /// Where the queue's posts come from, to choose between in its name (the home timeline's tabs), if anything.
    var sources: [Topic] = []
    var chooseSource: ((String) -> Void)?

    @State private var hovered: String?
    /// A card clicked once, taken a moment later unless a second click opens it instead.
    @State private var clicked: (id: String, take: Task<Void, Never>)?
    @State private var available: CGFloat = 0

    static var cardWidth: CGFloat { 196 }
    /// How far a card in the pile turns away.
    private static var turn: Double { 58 }
    /// rotation3DEffect's perspective: SwiftUI puts the eye max(width, height) / perspective from the card.
    private static var perspective: CGFloat { 0.45 }
    /// How much of each card in the pile shows: as much as lets the row fit, within these.
    private static var strips: ClosedRange<CGFloat> { 26...110 }
    private static var spacing: CGFloat { 12 }
    /// Room above and below the cards for their near edges, which perspective makes taller, and the lift.
    private static var depth: CGFloat { 14 }
    private static var labelWidth: CGFloat { 64 }

    var body: some View {
        HStack(spacing: 10) {
            if flow == .toRight { label }
            if items.isEmpty {
                Text(L("暂无", "None yet"))
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .frame(width: Self.cardWidth, height: QueueCard.height + Self.depth * 2)
            } else {
                deck
                    .frame(maxWidth: .infinity, alignment: flow == .toRight ? .trailing : .leading)
            }
            if flow == .toLeft { label }
        }
        .frame(maxWidth: .infinity, alignment: flow == .toRight ? .trailing : .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: row.map(\.id))
    }

    // MARK: What shows

    /// How many items fit the room with the narrowest strips: the next out, and a strip each.
    private var shownCount: Int {
        let room = available - Self.labelWidth - 10
        guard room > 0 else { return min(items.count, 8) }
        let fixed = Self.cardWidth
        guard room > fixed else { return 1 }
        return min(items.count, Int((room - fixed) / Self.strips.lowerBound) + 1)
    }

    /// The items shown, from the in end to the out end.
    private var row: [Item] { Array(items.prefix(shownCount).reversed()) }

    /// How much of each card in the pile shows.
    private var strip: CGFloat {
        let count = row.count
        guard count > 1 else { return Self.strips.upperBound }
        let room = available - Self.labelWidth - 10 - Self.cardWidth
        return min(max(room / CGFloat(count - 1), Self.strips.lowerBound), Self.strips.upperBound)
    }

    // MARK: The pile

    /// Whether a card lies flat: the next out (the last of the row) always, and the one drawn out.
    private func flat(_ index: Int) -> Bool {
        index == row.count - 1 || row[index].id == hovered
    }

    private func angle(_ index: Int) -> Double { flat(index) ? 0 : Self.turn }

    /// A turned card's half widths as seen: the half toward the in end, turned toward the eye, grows; the other,
    /// turned away, shrinks (the turned half width, scaled by eye distance over its distance).
    private static func halves(turn: Double) -> (near: CGFloat, far: CGFloat) {
        let half = cardWidth / 2
        let eye = max(cardWidth, QueueCard.height) / perspective
        let radians = turn * .pi / 180
        let across = half * cos(radians), toward = half * sin(radians)
        return (across * eye / (eye - toward), across * eye / (eye + toward))
    }

    /// Where the cards lie, in the deck: each card's span and centre as seen, and the row's width. The row is laid
    /// out as it lies at rest (every card turned but the next out, a strip apart), so drawing a card out moves no
    /// other: the one drawn out turns flat where it lies, as far toward the out end as it fits, over the others.
    /// Flowing left, the row is mirrored.
    private var layout: (lefts: [CGFloat], centers: [CGFloat], rights: [CGFloat], width: CGFloat) {
        var lefts: [CGFloat] = [], centers: [CGFloat] = [], rights: [CGFloat] = []
        var x: CGFloat = 0
        let strip = strip
        let (near, far) = Self.halves(turn: Self.turn)
        let last = row.count - 1
        for index in row.indices {
            if index == last {
                lefts.append(x); centers.append(x + Self.cardWidth / 2); rights.append(x + Self.cardWidth)
            } else {
                lefts.append(x); centers.append(x + near); rights.append(x + near + far)
                x += strip
            }
        }
        let width = rights.max() ?? 0
        // The card drawn out, flat over its place, kept within the row.
        if let index = row.indices.first(where: { row[$0].id == hovered }), index != last {
            let start = min(lefts[index], width - Self.cardWidth)
            lefts[index] = start; centers[index] = start + Self.cardWidth / 2; rights[index] = start + Self.cardWidth
        }
        guard flow == .toLeft else { return (lefts, centers, rights, width) }
        return (rights.map { width - $0 }, centers.map { width - $0 }, lefts.map { width - $0 }, width)
    }

    /// Bottom to top: each card lies on the one before it from the in end, and the card drawn out lies on them all.
    private func depthOrder(_ index: Int) -> Double {
        row[index].id == hovered ? Double(row.count + 1) : Double(index)
    }

    /// The deck, clicked: a click takes the card at once, unless a double click does something else with it; then
    /// the click waits the system's double-click time for a second one.
    private var deck: some View {
        cards.onTapGesture {
            guard let item = pointed else { return }
            if let clicked, clicked.id == item.id {
                clicked.take.cancel()
                self.clicked = nil
                hovered = nil
                open?(item)
                return
            }
            guard open != nil, opensAtClick?(item) != true else {
                hovered = nil
                take(item)
                return
            }
            clicked?.take.cancel()
            clicked = (item.id, Task { @MainActor in
                try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
                guard !Task.isCancelled else { return }
                clicked = nil
                hovered = nil
                take(item)
            })
        }
    }

    private var cards: some View {
        let (lefts, centers, rights, width) = layout
        return ZStack(alignment: .topLeading) {
            ForEach(Array(row.enumerated()), id: \.element.id) { index, item in
                card(item, index: index, center: centers[index])
            }
        }
        .frame(width: max(width, 1), height: QueueCard.height + Self.depth * 2, alignment: .topLeading)
        .background(alignment: .bottom) {
            // The ground under the pile.
            Ellipse()
                .fill(.black.opacity(0.10))
                .frame(height: 12)
                .blur(radius: 7)
                .offset(y: -Self.depth + 8)
                .allowsHitTesting(false)
        }
        .contentShape(.rect)
        .onContinuousHover(coordinateSpace: .local) { phase in
            var id: String?
            if case .active(let point) = phase {
                // The card on top where the pointer is, as the cards lie now.
                id = row.indices.sorted { depthOrder($0) > depthOrder($1) }
                    .first { lefts[$0] <= point.x && point.x <= rights[$0] }
                    .map { row[$0].id }
            }
            guard id != hovered else { return }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { hovered = id }
        }

    }

    /// The card under the pointer, as clicked.
    private var pointed: Item? {
        hovered.flatMap { id in items.first { $0.id == id } }
    }

    private func card(_ item: Item, index: Int, center: CGFloat) -> some View {
        let turn = angle(index) * (flow == .toRight ? 1 : -1)
        let next = index == row.count - 1
        let drawn = item.id == hovered && !next
        let shadow: Double = drawn ? 0.28 : next ? 0.14 : 0.06
        let y = Self.depth + QueueCard.height / 2 - (drawn ? 7 : 0)
        return dressed(item, index: index, next: next)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WorkbenchView.space)) } action: { report?(item.id, $0) }
            .rotation3DEffect(.degrees(turn), axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: Self.perspective)
            .shadow(color: .black.opacity(shadow), radius: drawn ? 14 : next ? 8 : 3, y: drawn ? 8 : next ? 4 : 2)
            .position(x: center, y: y)
            .zIndex(depthOrder(index))
            .contextMenu {
                if let open {
                    Button(L("查看详情", "Show Details"), systemImage: "arrow.up.forward.app") { open(item) }
                } else {
                    Button(takeHelp, systemImage: "arrow.up") { take(item) }
                }
                Button(L("移出队列", "Remove from Queue"), systemImage: "xmark") { drop(item) }
            }
            .help(next ? nextLabel + L("；点击", "; click: ") + takeHelp : takeHelp)
            // An item coming in slides in at the in end; one going out leaves at once (a post flies on, see
            // WorkbenchView).
            .transition(.asymmetric(insertion: .move(edge: flow == .toRight ? .leading : .trailing).combined(with: .opacity),
                                    removal: .identity))
    }

    /// The card on its own surface, lit from the in end: a turned card darkens toward its far edge and further
    /// back in the pile; the next out has an accent ring.
    private func dressed(_ item: Item, index: Int, next: Bool) -> some View {
        let turn = angle(index)
        let turned = sin(turn * .pi / 180)
        let back = turn > 1 ? min(Double(row.count - 1 - index), 8) * 0.012 : 0
        return face(item)
            .background { QueueSurface(next: next) }
            .overlay {
                // Light falls on the near edge; the far edge, turned away, is in shade.
                RoundedRectangle(cornerRadius: QueueSurface.radius, style: .continuous)
                    .fill(LinearGradient(colors: [.black.opacity(turned * 0.02 + back), .black.opacity(turned * 0.2 + back)],
                                         startPoint: flow == .toRight ? .leading : .trailing,
                                         endPoint: flow == .toRight ? .trailing : .leading))
                    .allowsHitTesting(false)
            }
            .overlay(alignment: flow == .toRight ? .topTrailing : .topLeading) { badge(item, next: next) }
            .frame(width: Self.cardWidth)
    }

    @ViewBuilder
    private func badge(_ item: Item, next: Bool) -> some View {
        if next {
            Text(L("下一张", "Next"))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .frame(height: 14)
                .background(Color.accentColor.gradient, in: .capsule)
                .shadow(color: Color.accentColor.opacity(0.35), radius: 3, y: 1)
                .offset(x: flow == .toRight ? -10 : 10, y: -7)
        } else if item.id == hovered {
            Button {
                drop(item)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .frame(width: 18, height: 18)
                    .background(.regularMaterial, in: .circle)
            }
            .buttonStyle(.plain)
            .offset(x: flow == .toRight ? 6 : -6, y: -6)
            .help(L("移出队列", "Remove from Queue"))
            .transition(.opacity)
        }
    }

    // MARK: Around it

    /// The queue's name, or where its posts come from, with a menu to choose another.
    @ViewBuilder
    private var name: some View {
        if let chooseSource, sources.count > 1 {
            let current = sources.first(where: \.selected)
            Menu {
                TopicMenuItems(topics: sources, select: chooseSource)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: symbol)
                    Text(current?.label ?? title).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("切换时间线：已在队列里的帖子不动，新帖子排在后面", "Switch timeline: posts already queued stay, new ones join behind"))
        } else {
            Label(title, systemImage: symbol)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        }
    }

    /// The queue's name and size, and how many wait beyond the row, at the in end.
    private var label: some View {
        VStack(alignment: flow == .toRight ? .trailing : .leading, spacing: 3) {
            name
            Text("\(items.count)")
                .font(.headline)
                .monospacedDigit()
                .contentTransition(.numericText())
            if items.count > row.count {
                Text(L("+\(items.count - row.count) 未显示", "+\(items.count - row.count) more"))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: Self.labelWidth, alignment: flow == .toRight ? .trailing : .leading)
    }
}

/// A queue card's surface: the card's colour, a sheen along the top, a hairline edge; the next out ringed in the
/// accent colour.
struct QueueSurface: View {
    static let radius: CGFloat = 12
    var next = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        shape
            .fill(dark ? Color(white: 0.17) : .white)
            .overlay {
                shape.fill(LinearGradient(colors: [.white.opacity(dark ? 0.07 : 0.6), .clear],
                                          startPoint: .top, endPoint: .center))
            }
            .overlay {
                shape.strokeBorder(next ? Color.accentColor.opacity(0.55)
                                        : (dark ? Color.white.opacity(0.1) : Color.black.opacity(0.08)),
                                   lineWidth: next ? 1.25 : 0.5)
            }
            .overlay {
                if next {
                    shape.stroke(Color.accentColor.opacity(0.18), lineWidth: 4).blur(radius: 3)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
