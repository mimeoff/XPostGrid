import SwiftUI

struct ActionBar: View {
    let post: FeedPost
    let model: ReaderModel

    var body: some View {
        HStack(spacing: 0) {
            button("reply", "bubble.left", L("回复", "Reply"))
            Spacer(minLength: 2)
            button("repost", "arrow.2.squarepath", L("转帖", "Repost"), activeColor: .green)
            Spacer(minLength: 2)
            button("like", "heart", L("喜欢", "Like"), activeSymbol: "heart.fill", activeColor: .pink)
            Spacer(minLength: 2)
            button("analytics", "chart.bar", L("查看", "Views"))
            Spacer(minLength: 2)
            button("bookmark", "bookmark", L("书签", "Bookmark"), activeSymbol: "bookmark.fill", activeColor: .blue)
            button("share", "square.and.arrow.up", L("分享", "Share"))
                .padding(.leading, 6)
        }
        .padding(.top, 2)
    }

    private func button(_ action: String, _ symbol: String, _ label: String,
                        activeSymbol: String? = nil, activeColor: Color = .accentColor) -> ActionButton {
        ActionButton(post: post, model: model, action: action, symbol: symbol, label: label,
                     activeSymbol: activeSymbol, activeColor: activeColor)
    }
}

/// One of a card's buttons. It runs X's own button for the post, and passes its frame along so that X's menu
/// can open next to it.
struct ActionButton: View {
    let post: FeedPost
    let model: ReaderModel
    let action: String
    let symbol: String
    let label: String
    var activeSymbol: String?
    var activeColor: Color = .accentColor
    /// Like and bookmark switch as soon as they are clicked; X's own state replaces this once it comes back.
    @State private var pending: Bool?

    private var switches: Bool { action == "like" || action == "bookmark" }

    var body: some View {
        let state = post.actions[action]
        let active = pending ?? state?.active ?? false
        HStack(spacing: 4) {
            Image(systemName: active ? (activeSymbol ?? symbol) : symbol)
            if let count = state?.count, !count.isEmpty { Text(count).monospacedDigit() }
        }
        // A count stays on one line ("5.6万" split into "5.6" and "万" in a narrow column), and rather than wrap it
        // gets a little smaller when the bar runs out of room. It is not given a fixed size: with large counts the
        // bar was then wider than the card, which grew past its column over the next one.
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .font(.system(size: 13))
        .foregroundStyle(active ? activeColor : .secondary)
        .padding(.vertical, 3)
        .padding(.horizontal, 2)
        .animation(.snappy(duration: 0.2), value: active)
        // The point clicked places X's menu next to the button. It is taken from the click, in the web view's
        // coordinates, rather than by following the button's frame, which changes as the cards scroll.
        .cardControl {
            run(at: NSApp.currentEvent.map { model.webView.convert($0.locationInWindow, from: nil) })
        }
        .accessibilityAction { run(at: nil) }
        // X's reply composer is got ready while the pointer is on the button, so the click shows it at once.
        .onHover { inside in
            if inside, action == "reply" { model.prepareReply(to: post.path) }
        }
        .onChange(of: state?.active) { pending = nil }
        .accessibilityLabel(label)
        .help(label)
    }

    private func run(at point: CGPoint?) {
        // X's reply composer opens in a sheet of its own (see ReaderModel.replyPage).
        if action == "reply" {
            model.reply(to: post.path)
            return
        }
        let active = pending ?? post.actions[action]?.active ?? false
        if switches {
            let target = !active
            pending = target
            // Back to X's state if it has not followed in a while (a post far up the timeline can take
            // X several seconds to render again).
            Task {
                try? await Task.sleep(for: .seconds(12))
                if pending == target { pending = nil }
            }
        }
        model.cardAction(post.path, action, frame: point.map { CGRect(x: $0.x - 12, y: $0.y - 12, width: 24, height: 24) })
    }
}
