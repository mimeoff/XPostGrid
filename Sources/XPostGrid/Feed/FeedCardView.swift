import SwiftUI

struct FeedCardView: View, Equatable {
    let card: FeedCard
    let model: ReaderModel

    /// The model is the same for every card; only the card's content decides whether it is drawn again when the
    /// feed changes.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.card == rhs.card
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(card.members.enumerated()), id: \.element.id) { index, post in
                FeedPostView(post: post, model: model, continues: index < card.members.count - 1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { CardSurface() }
        .onAppear { model.cardShown(card.members.map(\.path), true) }
        .onDisappear { model.cardShown(card.members.map(\.path), false) }
    }
}

struct FeedPostView: View {
    let post: FeedPost
    let model: ReaderModel
    /// Another post of the thread follows in the same card.
    let continues: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar(url: post.avatar, size: 40)
                .frame(width: 40)

            VStack(alignment: .leading, spacing: 6) {
                if let social = post.social {
                    Label(social, systemImage: "arrow.2.squarepath")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline) {
                    if let author = post.author { AuthorLine(author: author) }
                    Spacer(minLength: 4)
                    ActionButton(post: post, model: model, action: "more", symbol: "ellipsis", label: L("更多", "More"))
                }
                if !post.text.isEmpty {
                    Text(post.attributedText)
                        .font(.system(size: 15))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note = post.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .cardControl { model.cardAction(post.path, "translation") }
                }
                if post.showMore {
                    Text(L("显示更多", "Show more")).font(.callout).foregroundStyle(.tint)
                }
                PhotoGrid(photos: post.photos)
                if let video = post.video {
                    InlineVideo(media: video) { model.openPost(post.path) }
                }
                if let link = post.link { LinkPreview(link: link) }
                if let quote = post.quote { QuoteView(quote: quote) }
                ActionBar(post: post, model: model)
            }
            .padding(.bottom, continues ? 14 : 0)
        }
        // The line down to the next post of the thread. Drawn over the row, which has its size already, rather than
        // as a flexible part of it: a line taking up "the rest of the height" inside a card sized by its content
        // made the card's height go back and forth on every layout.
        .overlay(alignment: .topLeading) {
            if continues {
                Capsule()
                    .fill(.secondary.opacity(0.35))
                    .frame(width: 2)
                    .padding(.top, 44)
                    .padding(.leading, 19)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .contentShape(.rect)
        .onTapGesture { model.openPost(post.path) }
        .environment(\.openURL, OpenURLAction { url in
            model.open(url)
            return .handled
        })
    }
}

struct AuthorLine: View {
    let author: FeedPost.Author

    var body: some View {
        HStack(spacing: 4) {
            Text(author.name).fontWeight(.semibold).lineLimit(1)
            if author.verified {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.blue).font(.caption)
            }
            Text([author.handle, author.time].filter { !$0.isEmpty }.joined(separator: " · "))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.system(size: 14))
    }
}

struct Avatar: View {
    let url: String?
    let size: CGFloat

    var body: some View {
        CachedImage(url: url.flatMap(URL.init(string:))) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Circle().fill(.quaternary)
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }
}

/// The card's surface. It looks like the Liquid Glass of the buttons (a translucent fill over the window's tint,
/// a bright rim catching the light from above, a soft shadow) but is drawn once, without the live blur that
/// Liquid Glass renders for every card on every frame of scrolling.
struct CardSurface: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        shape
            .fill(dark ? Color(white: 0.16).opacity(0.62) : Color.white.opacity(0.66))
            // The rim, in plain colours: a gradient here is drawn by the CPU for every card that scrolls in.
            .overlay { shape.strokeBorder(dark ? Color.white.opacity(0.12) : Color.white.opacity(0.85), lineWidth: 1) }
            .shadow(color: .black.opacity(dark ? 0.35 : 0.07), radius: 10, y: 4)
    }
}
