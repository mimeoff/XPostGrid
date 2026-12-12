import SwiftUI

/// The new notifications waiting to pop up, shown one at a time in the order they came, each for a few seconds.
/// The card under the pointer stays until the pointer leaves it.
@MainActor
final class NoticeCenter: ObservableObject {
    @Published private(set) var current: XNotice?
    /// How many wait behind the one shown.
    @Published private(set) var waiting = 0
    private var queue: [XNotice] = []
    private var shown = Set<String>()
    private var timer: Task<Void, Never>?
    private static let duration: Duration = .seconds(6)

    var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            if hovering { timer?.cancel() } else { schedule() }
        }
    }

    /// Adds notifications to the end of the queue, oldest first; one already shown or waiting is skipped.
    func enqueue(_ notices: [XNotice]) {
        let fresh = notices.filter { shown.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        if shown.count > 500 { shown = Set(fresh.map(\.id)) }
        queue += fresh
        if current == nil { advance() } else { waiting = queue.count }
    }

    /// Takes the card away and shows the next one, if any.
    func dismiss() { advance() }

    /// Takes every card away (the user went to X's notifications).
    func clear() {
        queue.removeAll()
        timer?.cancel()
        waiting = 0
        withAnimation(.smooth(duration: 0.25)) { current = nil }
    }

    private func advance() {
        timer?.cancel()
        let next = queue.isEmpty ? nil : queue.removeFirst()
        withAnimation(.spring(duration: 0.45, bounce: 0.18)) { current = next }
        waiting = queue.count
        schedule()
    }

    private func schedule() {
        timer?.cancel()
        guard current != nil, !hovering else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: Self.duration)
            guard !Task.isCancelled else { return }
            self?.advance()
        }
    }
}

/// The pop-up in the window's bottom right corner: the notification shown, with the ones waiting as cards stacked
/// behind it.
struct NoticeStack: View {
    @ObservedObject var center: NoticeCenter
    let open: (XNotice) -> Void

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
                NoticeCard(notice: notice, waiting: center.waiting,
                           open: { open(notice) }, close: center.dismiss, clearAll: center.clear)
                    .id(notice.id)
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .scale(scale: 0.92, anchor: .bottomTrailing).combined(with: .opacity)))
                    .onHover { center.hovering = $0 }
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
    let close: () -> Void
    let clearAll: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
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
                    if waiting > 0 {
                        Text(L("还有 \(waiting) 条新通知", "\(waiting) more new"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.tint)
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .frame(width: Self.width, alignment: .leading)
            .contentShape(.rect(cornerRadius: Self.radius))
        }
        .buttonStyle(.plain)
        // Tinted with the window's colour: the cards and pictures under it would show through plain glass.
        .glassEffect(Self.glass.interactive(), in: .rect(cornerRadius: Self.radius, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        .overlay(alignment: .topLeading) { closeButton }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L("新通知：", "New notification: ") + headline + (notice.excerpt.isEmpty ? "" : "，" + notice.excerpt))
        .accessibilityAction(named: L("关闭", "Close"), close)
        .contextMenu {
            Button(L("打开", "Open"), action: open)
            Button(L("关闭", "Close"), action: close)
            if waiting > 0 { Button(L("全部关闭", "Close All"), action: clearAll) }
        }
    }

    /// For a reply or mention X shows the post itself: the line says what it is.
    private var headline: String {
        switch notice.kind {
        case .reply: return L("\(notice.headline) 回复了你", "\(notice.headline) replied to you")
        case .mention: return L("\(notice.headline) 提到了你", "\(notice.headline) mentioned you")
        default: return notice.headline
        }
    }

    private var symbol: String {
        switch notice.kind {
        case .like: return "heart.fill"
        case .repost: return "arrow.2.squarepath"
        case .follow: return "person.fill"
        case .reply: return "arrowshape.turn.up.left.fill"
        case .mention: return "at"
        case .other: return "bell.fill"
        }
    }

    private var color: Color {
        switch notice.kind {
        case .like: return Color(red: 0.98, green: 0.09, blue: 0.5)
        case .repost: return Color(red: 0, green: 0.73, blue: 0.49)
        case .follow, .reply, .mention: return Color(red: 0.11, green: 0.61, blue: 0.94)
        case .other: return Self.color(css: notice.tint) ?? .accentColor
        }
    }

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

    /// Shown while the pointer is on the card, in its corner as the system's notifications have it.
    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .offset(x: -6, y: -6)
        .opacity(hovering ? 1 : 0)
        .help(L("关闭", "Close"))
        .accessibilityHidden(true)
    }

    /// "rgb(r, g, b)" as X writes its icon colours.
    private static func color(css: String) -> Color? {
        let parts = css.split(whereSeparator: { !$0.isNumber && $0 != "." }).compactMap { Double($0) }
        guard parts.count >= 3 else { return nil }
        return Color(red: parts[0] / 255, green: parts[1] / 255, blue: parts[2] / 255)
    }
}
