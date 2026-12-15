import SwiftUI

/// The people answered as a bagua, from the centre out:
/// - the taiji, its two halves (两仪) the replies to people answered often and to those answered now and then;
/// - round it a ring (四象) in the four ties' colours (mutual, follows only you, only you follow, neither), each
///   as long as its people's sectors;
/// - then the eight sectors (八卦), each tie by often or now and then, as wide as their people need, an empty one
///   left out.
/// In each sector the people's pictures, packed outward from the centre: the most answered nearest it and largest,
/// ringed in their tie's colour. Everyone is shown: the pictures shrink to fit, and grow with the space there is.
struct ReplyBagua: View {
    let rows: [ReplyAnalysisView.Row]
    let totals: ReplyAnalysisView.Totals
    let often: Int
    let dark: Bool
    let open: (String) -> Void

    @State private var hovered: Int?
    @State private var memo = Memo()

    /// A sector: its tie (nil, neither follows) and whether it holds the often answered.
    struct Sector: Identifiable {
        let index: Int
        let tie: RelationTie?
        let often: Bool
        var id: Int { index }

        /// Its trigram, in the order of the eight round the circle (乾 first, then clockwise).
        var trigram: String { ["☰", "☴", "☵", "☶", "☷", "☳", "☲", "☱"][index] }

        var name: String {
            let tie: String
            switch self.tie {
            case .mutual: tie = L("互关", "Mutual")
            case .fan: tie = L("关注我", "Follows you")
            case .notBack: tie = L("我关注", "You follow")
            case nil: tie = L("未关注", "Neither")
            }
            return tie + "·" + (often ? L("常", "often") : L("偶", "seldom"))
        }

        func color(dark: Bool) -> Color { tie?.color(dark: dark) ?? Color.gray }
    }

    static let sectors: [Sector] = {
        let ties: [RelationTie?] = [.mutual, .fan, .notBack, nil]
        return ties.enumerated().flatMap { index, tie in
            [Sector(index: index * 2, tie: tie, often: true), Sector(index: index * 2 + 1, tie: tie, often: false)]
        }
    }()

    struct Placed {
        let row: ReplyAnalysisView.Row
        let sector: Int
        let point: CGPoint
        let size: CGFloat
    }

    struct Span {
        let sector: Sector
        let from: Double
        let to: Double
        let people: Int
    }

    /// Where everything goes at one size.
    struct Layout {
        var center = CGPoint.zero
        var core: CGFloat = 0
        var outer: CGFloat = 0
        /// Each sector shown: its span (radians, clockwise from the right) and how many people it holds.
        var spans: [Span] = []
        var faces: [Placed] = []
    }

    /// The last layout, kept while the size and the people are the same (a hover redraws, it does not re-pack).
    final class Memo {
        var key = ""
        var layout = Layout()
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = layout(for: geometry.size)
            ZStack {
                ForEach(Array(layout.spans.enumerated()), id: \.offset) { _, span in
                    Wedge(center: layout.center, inner: layout.core + 14, outer: layout.outer,
                          from: span.from, to: span.to)
                        .stroke(Color.primary.opacity(dark ? 0.1 : 0.08), lineWidth: 1)
                }
                fourImages(layout)
                Taiji(dark: dark)
                    .frame(width: layout.core * 2, height: layout.core * 2)
                    .position(layout.center)
                twoForms(layout)
                ForEach(Array(layout.spans.enumerated()), id: \.offset) { _, span in
                    label(span, layout)
                }
                ForEach(layout.faces, id: \.row.id) { item in
                    BaguaFace(item: item, dark: dark, dimmed: hovered.map { $0 != item.sector } ?? false,
                              hover: { hovered = $0 ? item.sector : (hovered == item.sector ? nil : hovered) },
                              open: open)
                        .position(item.point)
                }
            }
            .animation(.smooth(duration: 0.2), value: hovered)
        }
    }

    // MARK: Around the centre

    /// The ring of the four ties (四象), each as long as its two sectors together.
    private func fourImages(_ layout: Layout) -> some View {
        let ties: [RelationTie?] = [.mutual, .fan, .notBack, nil]
        return ZStack {
            ForEach(Array(ties.enumerated()), id: \.offset) { _, tie in
                let mine = layout.spans.filter { $0.sector.tie == tie }
                if let from = mine.map(\.from).min(), let to = mine.map(\.to).max() {
                    Wedge(center: layout.center, inner: layout.core + 4, outer: layout.core + 10,
                          from: from + 0.01, to: to - 0.01)
                        .fill(tie?.color(dark: dark) ?? Color.gray.opacity(0.7))
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// The taiji's halves (两仪): the replies to people answered often (yin) and now and then (yang), each a share.
    private func twoForms(_ layout: Layout) -> some View {
        let oftenReplies = rows.filter { $0.count >= often }.reduce(0) { $0 + $1.count }
        let whole = max(1, totals.replies)
        let share = Int((Double(oftenReplies) / Double(whole) * 100).rounded())
        let core = layout.core, center = layout.center
        let font = min(max(core / 6, 10), 15)
        return ZStack {
            VStack(spacing: 0) {
                Text(L("常回复", "Often")).font(.system(size: font * 0.75))
                Text("\(share)%").font(.system(size: font, weight: .bold)).monospacedDigit()
            }
            .foregroundStyle(dark ? Color.black : Color.white)
            .position(x: center.x - core * 0.42, y: center.y - core * 0.28)
            VStack(spacing: 0) {
                Text(L("偶尔", "Seldom")).font(.system(size: font * 0.75))
                Text("\(100 - share)%").font(.system(size: font, weight: .bold)).monospacedDigit()
            }
            .foregroundStyle(dark ? Color.white : Color.black)
            .position(x: center.x + core * 0.42, y: center.y + core * 0.28)
        }
        .help(L("常回复：回复 \(often) 次及以上的人；偶尔：其余的人", "Often: people answered \(often) times or more"))
    }

    /// A sector's name along its rim, following the circle: its trigram, tie and how often, and how many people.
    private func label(_ span: Span, _ layout: Layout) -> some View {
        let font = min(max(layout.outer / 30, 11), 14)
        let dimmed = hovered.map { $0 != span.sector.index } ?? false
        let color = span.sector.color(dark: dark)
        return ArcText(parts: [(span.sector.trigram + " ", color, .regular),
                               (span.sector.name, color, .semibold),
                               ("  \(span.people)", Color.secondary, .regular)],
                       size: font, center: layout.center, radius: layout.outer + 12, angle: (span.from + span.to) / 2)
            .opacity(dimmed ? 0.35 : 1)
            .allowsHitTesting(false)
    }

    // MARK: Laying out

    private func layout(for size: CGSize) -> Layout {
        let people = rows.map { "\($0.id):\($0.count):\($0.tie.map { "\($0)" } ?? "-")" }.joined(separator: ",")
        let key = "\(Int(size.width))x\(Int(size.height)) \(often) " + people
        if memo.key == key { return memo.layout }
        let layout = Self.pack(rows, often: often, in: size)
        memo.key = key
        memo.layout = layout
        return layout
    }

    /// A picture's size before scaling, by how often its person was answered.
    private static func base(_ count: Int) -> CGFloat {
        switch count {
        case ..<2: 1
        case 2: 1.3
        case 3...4: 1.6
        default: 2
        }
    }

    static func pack(_ rows: [ReplyAnalysisView.Row], often: Int, in size: CGSize) -> Layout {
        var layout = Layout()
        layout.center = CGPoint(x: size.width / 2, y: size.height / 2)
        // Room round the rim for the labels.
        layout.outer = max(90, min(size.width, size.height) / 2 - 30)
        layout.core = layout.outer * 0.2
        let inner = layout.core + 18, outer = layout.outer - 2
        let groups = sectors.map { sector in
            rows.filter { $0.tie == sector.tie && ($0.count >= often) == sector.often }
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0.likes > $1.likes }
        }
        let shown = sectors.indices.filter { !groups[$0].isEmpty }
        guard !shown.isEmpty else { return layout }

        // A unit picture's side: what fills about half the ring's area with everyone's pictures, but no larger than
        // reads well. Shrunk a step at a time until everyone fits.
        let area = Double.pi * Double(outer * outer - inner * inner)
        let units = rows.reduce(0.0) { $0 + Double(base($1.count) * base($1.count)) * Double.pi / 4 }
        var unit = min(CGFloat(sqrt(area * 0.5 / max(units, 1))), outer * 0.075, 40)
        for _ in 0..<12 {
            if let faces = attempt(groups: groups, shown: shown, unit: unit, inner: inner, outer: outer, into: &layout) {
                layout.faces = faces
                return layout
            }
            unit *= 0.9
        }
        layout.faces = attempt(groups: groups, shown: shown, unit: unit, inner: inner, outer: outer, into: &layout,
                               partial: true) ?? []
        return layout
    }

    /// Gives each sector its span (as much of the circle as its pictures' area, but at least room for its largest
    /// across) and packs its pictures; nil if someone did not fit, unless `partial`.
    private static func attempt(groups: [[ReplyAnalysisView.Row]], shown: [Int], unit: CGFloat, inner: CGFloat,
                                outer: CGFloat, into layout: inout Layout, partial: Bool = false) -> [Placed]? {
        let gap = 0.02
        let full = 2 * Double.pi - gap * Double(shown.count)
        let weights = shown.map { index in groups[index].reduce(0.0) { $0 + Double(base($1.count) * base($1.count)) } }
        let total = weights.reduce(0, +)
        let least = shown.map { index in Double((base(groups[index][0].count) * unit + 8) / ((inner + outer) / 2)) }
        // The sectors that need more than their share get their least; the rest share what is left by weight.
        let held = Set(shown.indices.filter { least[$0] > weights[$0] / total * full })
        let free = full - held.reduce(0.0) { $0 + least[$1] }
        let freeWeight = shown.indices.filter { !held.contains($0) }.reduce(0.0) { $0 + weights[$1] }
        let spans = shown.indices.map { held.contains($0) || freeWeight == 0 ? least[$0] : weights[$0] / freeWeight * free }
        // The first shown sector centred straight up, the rest clockwise.
        var from = -Double.pi / 2 - spans[0] / 2
        layout.spans = []
        var faces: [Placed] = []
        for (k, index) in shown.enumerated() {
            let to = from + spans[k]
            layout.spans.append(Span(sector: sectors[index], from: from, to: to, people: groups[index].count))
            if let placed = fill(groups[index], sector: index, from: from, to: to, unit: unit, inner: inner,
                                 outer: outer, center: layout.center) {
                faces += placed
            } else if !partial {
                return nil
            }
            from = to + gap
        }
        return faces
    }

    /// Packs a sector's pictures outward from its inner edge, each at the first place along the way (nearest the
    /// centre, then nearest the sector's middle) where it overlaps no other and stays inside.
    private static func fill(_ people: [ReplyAnalysisView.Row], sector: Int, from: Double, to: Double, unit: CGFloat,
                             inner: CGFloat, outer: CGFloat, center: CGPoint) -> [Placed]? {
        var placed: [Placed] = []
        let middle = (from + to) / 2
        let step: CGFloat = max(2, unit / 6)
        // Placed pictures by grid cell, so each test looks only at its neighbours.
        let cell = unit * 2 + 4
        var grid: [Int: [Int]] = [:]
        func key(_ x: Int, _ y: Int) -> Int { x &* 73_856_093 ^ y &* 19_349_663 }
        func clear(_ point: CGPoint, _ side: CGFloat) -> Bool {
            let cx = Int(floor(point.x / cell)), cy = Int(floor(point.y / cell))
            for dx in -1...1 {
                for dy in -1...1 {
                    for other in grid[key(cx + dx, cy + dy)] ?? [] {
                        let them = placed[other]
                        if hypot(them.point.x - point.x, them.point.y - point.y) < (them.size + side) / 2 + 2 { return false }
                    }
                }
            }
            return true
        }
        var start = inner
        for person in people {
            let side = base(person.count) * unit
            var spot: CGPoint?
            var r = max(start, inner + side / 2)
            search: while r + side / 2 <= outer {
                // The angle the picture's half-width takes at this distance, kept off the sector's edges.
                let margin = Double((side / 2 + 2) / r)
                let lowest = from + margin, highest = to - margin
                if lowest <= highest {
                    let angleStep = Double(step / r)
                    var offset = 0.0
                    while middle - offset >= lowest || middle + offset <= highest {
                        for angle in offset == 0 ? [middle] : [middle - offset, middle + offset]
                        where angle >= lowest && angle <= highest {
                            let point = CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
                            if clear(point, side) {
                                spot = point
                                break search
                            }
                        }
                        offset += angleStep
                    }
                }
                r += step
            }
            guard let spot else { return nil }
            grid[key(Int(floor(spot.x / cell)), Int(floor(spot.y / cell))), default: []].append(placed.count)
            placed.append(Placed(row: person, sector: sector, point: spot, size: side))
            // The next (no larger) need not look nearer the centre than a little inside this one.
            start = max(inner, hypot(spot.x - center.x, spot.y - center.y) - side * 1.5)
        }
        return placed
    }
}

/// One person's picture: ringed in the tie's colour, their count on it from two replies, larger under the pointer;
/// it opens their profile.
private struct BaguaFace: View {
    let item: ReplyBagua.Placed
    let dark: Bool
    let dimmed: Bool
    let hover: (Bool) -> Void
    let open: (String) -> Void
    @State private var up = false

    var body: some View {
        let color = item.row.tie?.color(dark: dark) ?? Color.gray.opacity(0.6)
        Button { open(item.row.id) } label: {
            Avatar(url: item.row.avatar, size: item.size)
                .overlay(Circle().strokeBorder(color, lineWidth: max(1.5, item.size / 16)))
                .overlay(alignment: .bottomTrailing) {
                    if item.row.count >= 2 {
                        Text("\(item.row.count)")
                            .font(.system(size: max(8, item.size / 4), weight: .bold))
                            .monospacedDigit()
                            .padding(.horizontal, 3)
                            .frame(minWidth: max(12, item.size / 2.8), minHeight: max(12, item.size / 2.8))
                            .background(Capsule().fill(color))
                            .foregroundStyle(.white)
                            .offset(x: item.size * 0.08, y: item.size * 0.04)
                    }
                }
                .scaleEffect(up ? 1.25 : 1)
                .shadow(color: .black.opacity(up ? 0.35 : 0), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .opacity(dimmed ? 0.3 : 1)
        .zIndex(up ? 1 : 0)
        .onHover { inside in
            up = inside
            hover(inside)
        }
        .animation(.smooth(duration: 0.15), value: up)
        .help("\(item.row.name) @\(item.row.id) · " + L("回复 \(item.row.count) 次，收到 \(item.row.likes) 个赞",
                                                        "\(item.row.count) replies, \(item.row.likes) likes"))
    }
}

/// Words set along a circle, centred on `angle`, each letter turned to the circle: over the top half they run
/// clockwise, standing outward; under the bottom half they run the other way, standing inward, so they read upright.
private struct ArcText: View {
    let parts: [(String, Color, Font.Weight)]
    let size: CGFloat
    let center: CGPoint
    let radius: CGFloat
    let angle: Double

    private struct Letter {
        let text: String
        let color: Color
        let weight: Font.Weight
        let width: CGFloat
    }

    var body: some View {
        let letters = parts.flatMap { text, color, weight in
            text.map { character in
                let nsWeight: NSFont.Weight = weight == .semibold ? .semibold : .regular
                let width = NSAttributedString(string: String(character),
                                               attributes: [.font: NSFont.systemFont(ofSize: size, weight: nsWeight)]).size().width
                return Letter(text: String(character), color: color, weight: weight, width: width)
            }
        }
        // Below the middle the words run anticlockwise, and sit a little further out so they clear the rim.
        let below = sin(angle) > 0.05
        let r = below ? radius + size * 0.55 : radius
        let length = letters.reduce(0) { $0 + $1.width }
        let direction: Double = below ? -1 : 1
        var at = angle - direction * Double(length / 2 / r)
        var placed: [(Letter, Double)] = []
        for letter in letters {
            let half = Double(letter.width / 2 / r)
            at += direction * half
            placed.append((letter, at))
            at += direction * half
        }
        return ZStack {
            ForEach(Array(placed.enumerated()), id: \.offset) { _, item in
                let (letter, a) = item
                Text(letter.text)
                    .font(.system(size: size, weight: letter.weight))
                    .foregroundStyle(letter.color)
                    .fixedSize()
                    .rotationEffect(.radians(a + (below ? -Double.pi / 2 : Double.pi / 2)))
                    .position(x: center.x + r * cos(a), y: center.y + r * sin(a))
            }
        }
    }
}

/// A ring's slice, from `from` to `to` (radians, clockwise from the right as drawn).
private struct Wedge: Shape {
    let center: CGPoint
    let inner: CGFloat
    let outer: CGFloat
    let from: Double
    let to: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let steps = max(8, Int((to - from) * 40))
        for k in 0...steps {
            let angle = from + (to - from) * Double(k) / Double(steps)
            let point = CGPoint(x: center.x + outer * cos(angle), y: center.y + outer * sin(angle))
            if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        for k in (0...steps).reversed() {
            let angle = from + (to - from) * Double(k) / Double(steps)
            path.addLine(to: CGPoint(x: center.x + inner * cos(angle), y: center.y + inner * sin(angle)))
        }
        path.closeSubpath()
        return path
    }
}

/// The taiji: a circle of two halves, each with its head in the other and an eye of the other's colour.
private struct Taiji: View {
    let dark: Bool

    var body: some View {
        let yin = dark ? Color(white: 0.88) : Color(white: 0.12)
        let yang = dark ? Color(white: 0.16) : Color(white: 0.97)
        GeometryReader { geometry in
            let r = min(geometry.size.width, geometry.size.height) / 2
            let c = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            ZStack {
                Circle().fill(yin)
                YangHalf(center: c, radius: r).fill(yang)
                Circle().fill(yang).frame(width: r / 4, height: r / 4).position(x: c.x, y: c.y + r / 2)
                Circle().fill(yin).frame(width: r / 4, height: r / 4).position(x: c.x, y: c.y - r / 2)
                Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(dark ? 0.4 : 0.15), radius: 10, y: 3)
    }
}

/// The light half: the right of the circle, swelling into the left below the middle and giving way above it.
private struct YangHalf: Shape {
    let center: CGPoint
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let c = center, r = radius
        func arc(_ around: CGPoint, _ radius: CGFloat, from: Double, to: Double) {
            let steps = 48
            for k in 0...steps {
                let angle = from + (to - from) * Double(k) / Double(steps)
                let point = CGPoint(x: around.x + radius * cos(angle), y: around.y + radius * sin(angle))
                if path.isEmpty { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
        arc(c, r, from: -Double.pi / 2, to: Double.pi / 2)
        arc(CGPoint(x: c.x, y: c.y + r / 2), r / 2, from: Double.pi / 2, to: 3 * Double.pi / 2)
        arc(CGPoint(x: c.x, y: c.y - r / 2), r / 2, from: Double.pi / 2, to: -Double.pi / 2)
        path.closeSubpath()
        return path
    }
}
