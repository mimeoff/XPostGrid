import SwiftUI

struct FeedCardView: View, Equatable {
    let card: FeedCard
    let model: ReaderModel
    /// The pointer is over the card.
    @State private var hovering = false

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
        // The card under the pointer turns into live Liquid Glass. It is the only card at a time to have it: live
        // glass under every card held up the scrolling.
        // The glass is only there while it shows: a glass effect left on every card (even an empty one) slowed
        // the scrolling down.
        .background {
            if hovering {
                Color.clear
                    .glassEffect(.regular, in: .rect(cornerRadius: CardArt.radius, style: .continuous))
                    .transition(.opacity)
            } else {
                CardSurface()
                    .transition(.opacity)
            }
        }
        .onHover { inside in
            // Cards passing under a still pointer while the feed scrolls stay as they are.
            let glass = inside && !model.scrolling
            guard glass != hovering else { return }
            withAnimation(.smooth(duration: 0.25)) { hovering = glass }
        }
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

/// The card's surface: content, so not live Liquid Glass (which blurs what is behind every card on every frame), but
/// a surface drawn once as an image and stretched to each card's size by the GPU. That leaves room for what makes it
/// look like more than a flat panel: a fill a touch lighter at the top, a rim catching the light from above, in dark
/// mode a faint sheen along the top, and a close and a wide shadow.
struct CardSurface: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(nsImage: CardArt.image(dark: colorScheme == .dark))
            .resizable(capInsets: CardArt.caps, resizingMode: .stretch)
            .padding(-CardArt.margin)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The card surface as an image: corners and edges as they are drawn, the middle stretched (nine-slice).
@MainActor
enum CardArt {
    static let radius: CGFloat = 16
    /// Room around the card for its shadow.
    static let margin: CGFloat = 26
    /// Corners and edges kept as drawn: the shadow, the corner and the sheen along the top.
    private static let cap = margin + radius + 14
    static var caps: EdgeInsets { EdgeInsets(top: cap, leading: cap, bottom: cap, trailing: cap) }
    private static var images: [Bool: NSImage] = [:]

    static func image(dark: Bool) -> NSImage {
        if let image = images[dark] { return image }
        let image = draw(dark: dark)
        images[dark] = image
        return image
    }

    private static func draw(dark: Bool) -> NSImage {
        let scale: CGFloat = 2
        let side = cap * 2 + 2
        let pixels = Int(side * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return NSImage() }
        // Points, with y going down from the top.
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: scale, y: -scale)
        let card = CGRect(x: margin, y: margin, width: side - margin * 2, height: side - margin * 2)
        let path = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: card).cgPath
        func color(_ white: CGFloat, _ alpha: CGFloat) -> CGColor { CGColor(gray: white, alpha: alpha) }
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        func gradient(_ colors: [CGColor], from top: CGFloat, to bottom: CGFloat) {
            guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) else { return }
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: bottom),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        // Shadows are given in pixels and with y going up, whatever the transform.
        func shadow(y: CGFloat, blur: CGFloat, _ shadowColor: CGColor) {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -y * scale), blur: blur * scale, color: shadowColor)
            context.addPath(path)
            context.setFillColor(dark ? rgb(0.13, 0.135, 0.145) : rgb(1, 1, 1))
            context.fillPath()
            context.restoreGState()
        }
        shadow(y: 7, blur: 22, color(0, dark ? 0.40 : 0.075))
        shadow(y: 1, blur: 2, color(0, dark ? 0.45 : 0.06))

        context.saveGState()
        context.addPath(path)
        context.clip()
        // The fill, a touch lighter at the top: over a tall card the change stays near its top and bottom edges.
        gradient(dark ? [rgb(0.172, 0.177, 0.192), rgb(0.122, 0.126, 0.137)]
                      : [rgb(1, 1, 1), rgb(0.972, 0.976, 0.984)], from: card.minY, to: card.maxY)
        if dark {
            // A faint sheen along the top.
            gradient([color(1, 0.05), color(1, 0)], from: card.minY, to: card.minY + 30)
        }
        // The rim, inside the edge: brighter at the top, where the light comes from.
        context.addPath(path.copy(strokingWithWidth: 2, lineCap: .butt, lineJoin: .round, miterLimit: 1))
        context.clip()
        gradient(dark ? [color(1, 0.20), color(1, 0.07), color(1, 0.04)]
                      : [color(0, 0.05), color(0, 0.07), color(0, 0.11)], from: card.minY, to: card.maxY)
        context.restoreGState()

        guard let image = context.makeImage() else { return NSImage() }
        return NSImage(cgImage: image, size: NSSize(width: side, height: side))
    }
}
