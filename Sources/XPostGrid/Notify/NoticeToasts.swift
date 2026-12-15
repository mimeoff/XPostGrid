import SwiftUI

/// The new notifications waiting to pop up, shown one at a time in the order they came. A card stays until it is
/// opened or closed, so none goes by unseen; the next one then takes its place.
@MainActor
final class NoticeCenter: ObservableObject {
    @Published private(set) var current: XNotice?
    /// How many wait behind the one shown.
    @Published private(set) var waiting = 0
    private var queue: [XNotice] = []
    private var shown = Set<String>()
    /// The most kept waiting: past it the oldest go, as X's own list has them anyway.
    private static let limit = 30

    /// Adds notifications to the end of the queue, oldest first; one already shown or waiting is skipped. X words
    /// a notification anew as more happens about the same post ("A and 2 others liked…"): the newer wording takes
    /// the place of the one shown or waiting for it, rather than queuing a second card about the same thing.
    func enqueue(_ notices: [XNotice]) {
        let fresh = notices.filter { shown.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        if shown.count > 500 { shown = Set(fresh.map(\.id)) }
        for notice in fresh {
            if let current, Self.sameSubject(current, notice) {
                withAnimation(.smooth(duration: 0.25)) { self.current = notice }
            } else if let index = queue.firstIndex(where: { Self.sameSubject($0, notice) }) {
                queue[index] = notice
            } else {
                queue.append(notice)
            }
        }
        if queue.count > Self.limit { queue.removeFirst(queue.count - Self.limit) }
        if current == nil { advance() } else { waiting = queue.count }
    }

    /// Takes the card away and shows the next one, if any.
    func dismiss() { advance() }

    /// Takes every card away (closed all, or the user went to X's notifications).
    func clear() {
        queue.removeAll()
        waiting = 0
        withAnimation(.smooth(duration: 0.25)) { current = nil }
    }

    private func advance() {
        let next = queue.isEmpty ? nil : queue.removeFirst()
        withAnimation(.spring(duration: 0.45, bounce: 0.18)) { current = next }
        waiting = queue.count
    }

    /// Two notifications of one kind about one post (or person): later news of the same thing.
    private static func sameSubject(_ a: XNotice, _ b: XNotice) -> Bool {
        guard let link = a.link, link == b.link, a.kind == b.kind else { return false }
        // Replies and mentions are each a post of their own, with their own link: never the same.
        return a.kind != .reply && a.kind != .mention
    }
}

/// The pop-up in the window's bottom right corner: the notification shown, with the ones waiting as cards stacked
/// behind it.
struct NoticeStack: View {
    @ObservedObject var center: NoticeCenter
    let open: (XNotice) -> Void
    let reply: (XNotice) -> Void

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let notice = center.current {
                // Up to two cards peek out behind it while more wait.
                ForEach(0..<min(center.waiting, 2), id: \.self) { depth in
                    Color.clear
                        .frame(width: NoticeCard.width - CGFloat(depth + 1) * 20, height: 44)
                        .glassEffect(NoticeCard.glass, in: .rect(cornerRadius: NoticeCard.radius, style: .continuous))
                        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                        .offset(x: -CGFloat(depth + 1) * 10, y: CGFloat(depth + 1) * 9)
                        .opacity(1 - Double(depth) * 0.35)
                        .zIndex(-Double(depth + 1))
                        .transition(.opacity)
                }
                NoticeCard(notice: notice, waiting: center.waiting, open: { open(notice) },
                           reply: notice.canReply ? { reply(notice) } : nil,
                           close: center.dismiss, clearAll: center.clear)
                    .id(notice.id)
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .scale(scale: 0.92, anchor: .bottomTrailing).combined(with: .opacity)))
            }
        }
        .animation(.smooth(duration: 0.25), value: center.waiting)
        .padding(.trailing, 20)
        .padding(.bottom, 20)
    }
}

/// One notification: the kind's icon, who it is from and what happened, the post it is about, and when.
struct NoticeCard: View {
    static let width: CGFloat = 340
    static let radius: CGFloat = 18
    static let glass = Glass.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.72))

    let notice: XNotice
    let waiting: Int
    let open: () -> Void
    /// For a reply or mention: answers it in X's composer.
    let reply: (() -> Void)?
    let close: () -> Void
    let clearAll: () -> Void
    @State private var hovering = false
    /// When the card came: a click in its first moments was meant for the card before it (a second click on
    /// Close, which this card has just slid under), and does not open it.
    @State private var appeared = Date()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
                kindIcon
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        avatars
                        Spacer(minLength: 4)
                        if let time = notice.time {
                            Text(time, format: .relative(presentation: .named))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Text(headline)
                        .font(.callout.weight(.semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if !notice.excerpt.isEmpty {
                        Text(notice.excerpt)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // Room for the buttons laid over this corner (see actions).
                    if reply != nil || waiting > 0 { Color.clear.frame(height: 26) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .frame(width: Self.width, alignment: .leading)
            .contentShape(.rect(cornerRadius: Self.radius))
        // A reply or mention opens at a click; another notification closes at a click and opens at a double click.
        .gesture(TapGesture(count: 2).onEnded { if settled { open() } }
            .exclusively(before: TapGesture().onEnded {
                guard settled else { return }
                if notice.opensOnClick { open() } else { close() }
            }))
        .help(notice.kind == .follow ? L("点击查看关注者的主页", "Click to see who followed")
              : notice.opensOnClick ? L("点击查看详情", "Click to see it")
                                  : L("单击关闭，双击查看详情", "Click to close, double-click to see it"))
        // Tinted with the window's colour: the cards and pictures under it would show through plain glass.
        .glassEffect(Self.glass.interactive(), in: .rect(cornerRadius: Self.radius, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        // Over the glass, as the close button is: under it the card's own click would take theirs.
        .overlay(alignment: .bottomLeading) { actions }
        .overlay(alignment: .topLeading) { closeButton }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L("新通知：", "New notification: ") + headline + (notice.excerpt.isEmpty ? "" : "，" + notice.excerpt))
        .accessibilityAction(named: L("关闭", "Close"), close)
        .contextMenu {
            Button(L("打开", "Open"), action: open)
            if let reply { Button(L("回复", "Reply"), action: reply) }
            Button(L("关闭", "Close"), action: close)
            if waiting > 0 { Button(L("全部关闭", "Close All"), action: clearAll) }
        }
    }

    /// A click in the card's first moments was meant for the card before it (see appeared).
    private var settled: Bool { Date().timeIntervalSince(appeared) > 0.4 }

    private var headline: String { notice.line }
    private var symbol: String { notice.symbol }
    private var color: Color { notice.color }

    private var kindIcon: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(color.gradient, in: .circle)
            .accessibilityHidden(true)
    }

    private var avatars: some View {
        HStack(spacing: -7) {
            ForEach(Array(notice.actors.enumerated()), id: \.offset) { index, actor in
                CachedImage(url: actor.avatar) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(.quaternary)
                }
                .frame(width: 24, height: 24)
                .clipShape(.circle)
                .overlay(Circle().strokeBorder(.background.opacity(0.9), lineWidth: 1.5))
                .zIndex(Double(notice.actors.count - index))
            }
        }
        .accessibilityHidden(true)
    }

    /// Under the text: Reply for a reply or mention, and while more wait, how many with a way to close them all.
    @ViewBuilder
    private var actions: some View {
        if reply != nil || waiting > 0 {
            HStack(spacing: 8) {
                if let reply {
                    Button(action: reply) {
                        Label(L("回复", "Reply"), systemImage: "arrowshape.turn.up.left")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            // Not glass of its own: interactive glass inside the card's took the click.
                            .background(Color.accentColor.opacity(0.22), in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .help(L("在 X 的回复框中回复", "Reply in X's composer"))
                }
                Spacer(minLength: 0)
                if waiting > 0 {
                    Text(L("还有 \(waiting) 条", "\(waiting) more"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tint)
                    Button(L("全部关闭", "Close All"), action: clearAll)
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help(L("关闭所有新通知", "Close all new notifications"))
                }
            }
            .padding(.leading, 54)
            .padding(.trailing, 14)
            .padding(.bottom, 12)
        }
    }

    /// In its corner as the system's notifications have it; faint until the pointer is on the card, since the card
    /// stays until it is closed.
    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .offset(x: -6, y: -6)
        .opacity(hovering ? 1 : 0.45)
        .help(L("关闭", "Close"))
        .accessibilityHidden(true)
    }
}

extension XNotice {
    /// A reply or mention opens at a click: it is to be read and answered; so does a follow: who it is. Other
    /// notifications (likes, reposts…) close at a click, as seen, and open at a double click.
    var opensOnClick: Bool { kind == .reply || kind == .mention || kind == .follow }

    /// Where it opens: what it is about on X; for a follow of several people at once (X gives no link), the first
    /// one's profile.
    var target: String? {
        if let link { return link }
        guard kind == .follow, let handle = actors.first?.name,
              handle.range(of: #"^[A-Za-z0-9_]{1,15}$"#, options: .regularExpression) != nil else { return nil }
        return "/" + handle
    }

    /// What happened, in a line: for a reply or mention X shows the post itself, so the line says what it is.
    var line: String {
        switch kind {
        case .reply: return L("\(headline) 回复了你", "\(headline) replied to you")
        case .mention: return L("\(headline) 提到了你", "\(headline) mentioned you")
        default: return headline
        }
    }

    /// The kind's icon.
    var symbol: String {
        switch kind {
        case .like: return "heart.fill"
        case .repost: return "arrow.2.squarepath"
        case .follow: return "person.fill"
        case .reply: return "arrowshape.turn.up.left.fill"
        case .mention: return "at"
        case .other: return "bell.fill"
        }
    }

    /// The kind's colour, as X's.
    var color: Color {
        switch kind {
        case .like: return Color(red: 0.98, green: 0.09, blue: 0.5)
        case .repost: return Color(red: 0, green: 0.73, blue: 0.49)
        case .follow, .reply, .mention: return Color(red: 0.11, green: 0.61, blue: 0.94)
        case .other: return Self.color(css: tint) ?? .accentColor
        }
    }

    /// "rgb(r, g, b)" as X writes its icon colours.
    private static func color(css: String) -> Color? {
        let parts = css.split(whereSeparator: { !$0.isNumber && $0 != "." }).compactMap { Double($0) }
        guard parts.count >= 3 else { return nil }
        return Color(red: parts[0] / 255, green: parts[1] / 255, blue: parts[2] / 255)
    }
}
