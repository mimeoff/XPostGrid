import SwiftUI

struct ActionBar: View {
    let post: FeedPost
    let model: ReaderModel

    var body: some View {
        HStack(spacing: 0) {
            button("reply", "bubble.left", L("回复", "Reply"))
            Spacer(minLength: 4)
            button("repost", "arrow.2.squarepath", L("转帖", "Repost"), activeColor: .green)
            Spacer(minLength: 4)
            button("like", "heart", L("喜欢", "Like"), activeSymbol: "heart.fill", activeColor: .pink)
            Spacer(minLength: 4)
            button("analytics", "chart.bar", L("查看", "Views"))
            Spacer(minLength: 4)
            button("bookmark", "bookmark", L("书签", "Bookmark"), activeSymbol: "bookmark.fill", activeColor: .blue)
            button("share", "square.and.arrow.up", L("分享", "Share"))
                .padding(.leading, 10)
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
    @State private var frame: CGRect?

    var body: some View {
        let state = post.actions[action]
        let active = state?.active ?? false
        HStack(spacing: 4) {
            Image(systemName: active ? (activeSymbol ?? symbol) : symbol)
            if let count = state?.count, !count.isEmpty { Text(count).monospacedDigit() }
        }
        .font(.system(size: 13))
        .foregroundStyle(active ? activeColor : .secondary)
        .padding(.vertical, 3)
        .padding(.horizontal, 2)
        .cardControl { model.cardAction(post.path, action, frame: frame) }
        .accessibilityLabel(label)
        .help(label)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("detail")) } action: { frame = $0 }
    }
}
