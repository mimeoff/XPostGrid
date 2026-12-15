import SwiftUI

/// A post placed on the workbench, drawn the way X shows its kind: the line above it, the author, the text, what it
/// carries (photos, a video, a GIF, a link, a quoted post, a poll, an article, the next post of a thread), readers'
/// added context and the counts. A card is as tall as its post needs, up to `heights`' top (a longer post is cut
/// off), measured once before it is placed (see WorkbenchView's measuring).
///
/// Every length is a multiple of `unit` (1 on the workbench), so the card can be drawn larger or smaller with its
/// text laid out at that size rather than scaled as a picture.
struct WorkbenchCard: View {
    static let width: CGFloat = 300
    /// The heights a card may take: a longer post is cut off.
    static let heights: ClosedRange<CGFloat> = 120...600

    let post: QueuedPost
    /// For the post's buttons along the bottom, which use X's own (see ActionBar); without it, only the counts.
    var model: ReaderModel?
    var unit: CGFloat = 1
    /// The card's height; nil while it is measured, when it takes the height its post needs.
    var height: CGFloat?
    /// Only the post, with no card around it: one of a thread's later posts, inside the card of its first.
    var bare = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    var body: some View {
        if bare { opening(single) } else { opening(card) }
    }

    /// A click on the post (but on its buttons, links and the like, which take their own) opens it in the detail
    /// window, as a click on a timeline card does; a later post of a thread opens itself.
    @ViewBuilder
    private func opening(_ content: some View) -> some View {
        if let model {
            content
                .contentShape(.rect)
                .onTapGesture { model.openPost(post.id) }
                .help(L("点击查看帖子详情", "Click to see the post"))
        } else {
            content
        }
    }

    private var card: some View {
        Group {
            if height == nil { full.fixedSize(horizontal: false, vertical: true) } else { full }
        }
        .frame(width: Self.width * unit, height: height.map { $0 * unit }, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: 18 * unit, style: .continuous))
        .background { ground }
        .overlay {
            RoundedRectangle(cornerRadius: 18 * unit, style: .continuous)
                .strokeBorder(hovering ? Color.white.opacity(colorScheme == .dark ? 0.16 : 0.8) : Color.primary.opacity(0.08),
                              lineWidth: 1)
        }
        // Lifted, not scaled: a scaled card's text falls between pixels and blurs.
        .offset(y: hovering ? -2 * unit : 0)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: hovering)
        .onHover { inside in hovering = model != nil && inside }
    }

    /// The card's ground. Under the pointer it turns to Liquid Glass: the solid ground fades out over glass tinted
    /// toward it (white on a light desk, the card's grey on a dark one), so the text keeps its contrast.
    private var ground: some View {
        let shape = RoundedRectangle(cornerRadius: 18 * unit, style: .continuous)
        let dark = colorScheme == .dark
        let tint: Color = dark ? Color(white: 0.16).opacity(0.55) : Color.white.opacity(0.5)
        let shadow: Double = (dark ? 0.4 : 0.12) * (hovering ? 1.6 : 1)
        return ZStack {
            if hovering {
                shape.fill(.clear)
                    .glassEffect(.regular.tint(tint).interactive(), in: shape)
                    .transition(.opacity)
            }
            shape.fill(dark ? Color(white: 0.14) : .white)
                .opacity(hovering ? 0 : 1)
        }
        .shadow(color: .black.opacity(shadow), radius: (hovering ? 18 : 10) * unit, y: (hovering ? 8 : 4) * unit)
    }

    /// What sets the post apart, at the card's top right: an ad, and how its author stands with the account:
    /// following each other, followed, following the account, or neither: someone new, the one tag of strong
    /// colour, to stand out. None for the account's own posts.
    private var tagList: [(text: String, color: Color, strong: Bool)] {
        var list: [(text: String, color: Color, strong: Bool)] = []
        if post.promoted { list.append((L("广告", "Ad"), .orange, false)) }
        switch post.relation {
        case .mutual: list.append((L("互关", "Mutual"), .green, false))
        case .following: list.append((L("已关", "Following"), .blue, false))
        case .follower: list.append((L("被关", "Follows you"), .purple, false))
        case .stranger: if !post.promoted { list.append((L("新人", "New"), .pink, true)) }
        case .own, .unknown: break
        }
        return list
    }

    /// The tags as Liquid Glass capsules tinted with their colours: lightly, with the colour's text (deeper on a
    /// light card, brighter on a dark one); a strong tag deeply, with white text.
    @ViewBuilder
    private var tags: some View {
        let list = tagList
        if !list.isEmpty {
            let dark = colorScheme == .dark
            GlassEffectContainer(spacing: 4 * unit) {
                HStack(spacing: 4 * unit) {
                    ForEach(list, id: \.text) { tag in
                        Text(tag.text)
                            .font(font(10, tag.strong ? .bold : .semibold))
                            .foregroundStyle(tag.strong ? Color.white
                                             : tag.color.mix(with: dark ? .white : .black, by: dark ? 0.3 : 0.25))
                            .padding(.horizontal, 7 * unit)
                            .frame(height: 19 * unit)
                            .fixedSize()
                            .glassEffect(.regular.tint(tag.color.opacity(tag.strong ? (dark ? 0.75 : 0.85)
                                                                                    : (dark ? 0.3 : 0.18))),
                                         in: .capsule)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size * unit, weight: weight)
    }

    // MARK: The post

    /// The post, and the posts following it in the same card of X's timeline, each joined to the one before by a
    /// line down from its picture, as the timeline shows a thread.
    private var full: some View {
        VStack(alignment: .leading, spacing: 8 * unit) {
            single
            ForEach(post.following) { next in
                Capsule()
                    .fill(Color.secondary.opacity(0.35))
                    .frame(width: 2 * unit, height: 14 * unit)
                    .padding(.leading, 16 * unit)
                WorkbenchCard(post: next, model: model, unit: unit, bare: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14 * unit)
    }

    /// One post: who, what it says, what it carries, and its buttons.
    private var single: some View {
        VStack(alignment: .leading, spacing: 7 * unit) {
            header(avatar: 34)
            if let replyTo = post.replyTo {
                (Text(L("回复 ", "Replying to ")).foregroundStyle(.secondary) + Text(replyTo).foregroundStyle(.tint))
                    .font(font(11))
            }
            if !post.text.isEmpty {
                // With X's runs, as the timeline shows it: mentions, hashtags and links can be followed.
                Text(post.feed?.attributedText ?? AttributedString(post.text))
                    .font(font(13))
                    .lineSpacing(1.5 * unit)
                    .lineLimit(post.content == .none && post.note == nil ? 16 : 8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // How X translated it ("Translated from English by Grok · Show original"), as the timeline shows it;
            // a click switches between the translation and the original.
            if let translation = post.feed?.note {
                Text(translation)
                    .font(font(11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .cardControl(enabled: model != nil) { model?.cardAction(post.id, "translation") }
                    .help(L("在译文和原文之间切换", "Switch between the translation and the original"))
            }
            if post.showMore {
                Text(L("显示更多", "Show more")).font(font(13)).foregroundStyle(.tint)
            }
            carried
            if let note = post.note { noteBox(note) }
            counts
        }
    }

    // MARK: Parts

    private func header(avatar: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6 * unit) {
            if let context = post.context {
                Group {
                    switch context {
                    case .repost(let name): Label(L("\(name) 转帖了", "\(name) reposted"), systemImage: "arrow.2.squarepath")
                    case .pinned: Label(L("已置顶", "Pinned"), systemImage: "pin.fill")
                    case .social(let text):
                        Label(text, systemImage: text.range(of: "置顶|Pinned", options: .regularExpression) != nil
                              ? "pin.fill" : "arrow.2.squarepath")
                    }
                }
                .font(font(11, .semibold))
                .foregroundStyle(.secondary)
            }
            HStack(spacing: 9 * unit) {
                WorkbenchAvatar(author: post.author, size: avatar * unit)
                VStack(alignment: .leading, spacing: 1 * unit) {
                    HStack(spacing: 3 * unit) {
                        Text(post.author.name)
                            .font(font(15, .semibold))
                            .lineLimit(1)
                        if post.author.badge != .none {
                            Image(systemName: "checkmark.seal.fill")
                                .font(font(12))
                                .foregroundStyle(post.author.badge == .gold
                                                 ? Color(red: 0.89, green: 0.69, blue: 0.2) : Color.accentColor)
                        }
                    }
                    Text(post.author.handle + " · " + (post.promoted ? L("广告", "Ad") : post.time))
                        .font(font(12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4 * unit)
                if !bare { tags }
            }
        }
    }

    @ViewBuilder private var counts: some View {
        if let model, let feed = post.feed {
            ActionBar(post: feed, model: model)
        } else {
            staticCounts
        }
    }

    private var staticCounts: some View {
        HStack(spacing: 0) {
            ForEach([("bubble.left", post.replies), ("arrow.2.squarepath", post.reposts),
                     ("heart", post.likes), ("chart.bar", post.views)], id: \.0) { symbol, value in
                HStack(spacing: 3 * unit) {
                    Image(systemName: symbol)
                    Text(value).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(font(11))
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }

    /// What the post carries, drawn in full: made-up pictures, a link, a quoted post, a poll, an article, a thread.
    @ViewBuilder private var carried: some View {
        switch post.content {
        case .none:
            EmptyView()
        case .photos(let urls):
            photos(urls)
        case .video(let duration, let poster):
            picture(post.id, symbol: nil, height: 104, url: poster)
                .overlay {
                    Image(systemName: "play.fill")
                        .font(font(16))
                        .foregroundStyle(.white)
                        .frame(width: 34 * unit, height: 34 * unit)
                        .background(Color.accentColor, in: .circle)
                }
                .overlay(alignment: .bottomLeading) { if !duration.isEmpty { badge(duration) } }
        case .gif(let poster):
            picture(post.id, symbol: "face.smiling", height: 104, url: poster)
                .overlay(alignment: .bottomLeading) { badge("GIF") }
        case .link(let domain, let title, let image):
            VStack(alignment: .leading, spacing: 3 * unit) {
                picture(domain + title, symbol: "link", height: 88, url: image)
                    .overlay(alignment: .bottomLeading) { badge(title) }
                if !domain.isEmpty {
                    Text(L("来自 \(domain)", "From \(domain)")).font(font(10)).foregroundStyle(.secondary)
                }
            }
        case .quote(let author, let time, let text, let photo):
            HStack(alignment: .top, spacing: 7 * unit) {
                VStack(alignment: .leading, spacing: 3 * unit) {
                    HStack(spacing: 4 * unit) {
                        WorkbenchAvatar(author: author, size: 14 * unit)
                        Text(author.name).font(font(11, .semibold)).lineLimit(1)
                        Text(author.handle + " · " + time).font(font(10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(text).font(font(11)).lineLimit(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let photo { picture(author.handle, symbol: nil, height: 42, url: photo).frame(width: 42 * unit) }
            }
            .padding(8 * unit)
            .overlay(RoundedRectangle(cornerRadius: 10 * unit, style: .continuous).strokeBorder(.separator))
        case .poll(let options, let votes, let remaining):
            let leading = options.map(\.percent).max()
            VStack(alignment: .leading, spacing: 3 * unit) {
                ForEach(options, id: \.label) { option in
                    let winning = option.percent == leading
                    HStack {
                        Text(option.label)
                        Spacer()
                        Text("\(option.percent)%").monospacedDigit()
                    }
                    .font(font(10.5, winning ? .semibold : .regular))
                    .padding(.horizontal, 6 * unit)
                    .frame(height: 19 * unit)
                    .background(alignment: .leading) {
                        GeometryReader { proxy in
                            RoundedRectangle(cornerRadius: 4 * unit, style: .continuous)
                                .fill(winning ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.22))
                                .frame(width: proxy.size.width * CGFloat(option.percent) / 100)
                        }
                    }
                }
                Text("\(votes) · \(remaining)").font(font(10)).foregroundStyle(.secondary)
            }
        case .article(let title, let excerpt, let cover):
            VStack(alignment: .leading, spacing: 0) {
                picture(title, symbol: "doc.richtext", height: 60, rounded: false, url: cover)
                VStack(alignment: .leading, spacing: 2 * unit) {
                    Text(title).font(font(13, .bold)).lineLimit(2)
                    Text(excerpt).font(font(10.5)).foregroundStyle(.secondary).lineLimit(2)
                }
                .padding(8 * unit)
            }
            .clipShape(.rect(cornerRadius: 10 * unit, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10 * unit, style: .continuous).strokeBorder(.separator))
        case .thread(let next):
            HStack(alignment: .top, spacing: 7 * unit) {
                WorkbenchAvatar(author: post.author, size: 20 * unit)
                VStack(alignment: .leading, spacing: 2 * unit) {
                    Text(next).font(font(11)).lineLimit(3)
                    Text(L("显示此对话串", "Show this thread")).font(font(11)).foregroundStyle(.tint)
                }
            }
        }
    }

    /// One to four photos as X lays them out: one alone, two side by side, three with the first tall, four in a grid.
    private func photos(_ urls: [String]) -> some View {
        let gap = 2 * unit
        let count = urls.count
        let one = { (index: Int) in
            self.picture(post.id + String(index), symbol: count == 1 ? "photo" : nil, height: nil, rounded: false, url: urls[index])
        }
        return Group {
            switch count {
            case 1: one(0)
            case 2: HStack(spacing: gap) { one(0); one(1) }
            case 3: HStack(spacing: gap) { one(0); VStack(spacing: gap) { one(1); one(2) } }
            default:
                VStack(spacing: gap) {
                    HStack(spacing: gap) { one(0); one(1) }
                    HStack(spacing: gap) { one(2); one(3) }
                }
            }
        }
        .frame(height: 112 * unit)
        .clipShape(.rect(cornerRadius: 10 * unit, style: .continuous))
    }

    /// A picture at its address, filling its place; without one (or until it loads), a made-up picture: a gradient
    /// in a colour of its seed, with a symbol of what it stands for.
    private func picture(_ seed: String, symbol: String?, height: CGFloat?, rounded: Bool = true, url: String? = nil) -> some View {
        let hue = WorkbenchAvatar.hue(seed)
        let madeUp = LinearGradient(colors: [Color(hue: hue, saturation: 0.45, brightness: 0.62),
                                             Color(hue: (hue + 0.09).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.36)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                if let symbol {
                    Image(systemName: symbol).font(font(20)).foregroundStyle(.white.opacity(0.55))
                }
            }
        return Color.clear
            .overlay {
                if let url, !url.isEmpty {
                    CachedImage(url: URL(string: url)) { image in image.resizable().scaledToFill() } placeholder: { madeUp }
                } else {
                    madeUp
                }
            }
            .clipped()
            .frame(height: height.map { $0 * unit })
            .clipShape(.rect(cornerRadius: rounded ? 10 * unit : 0, style: .continuous))
    }

    /// A small label on a picture: a video's length, "GIF", a link's title.
    private func badge(_ text: String) -> some View {
        Text(text)
            .font(font(9.5, .semibold))
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 5 * unit)
            .padding(.vertical, 2 * unit)
            .background(.black.opacity(0.6), in: .rect(cornerRadius: 4 * unit, style: .continuous))
            .padding(6 * unit)
    }

    private func noteBox(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3 * unit) {
            Label(L("读者添加了背景信息", "Readers added context"), systemImage: "person.2.fill")
                .font(font(10.5, .semibold))
            Text(text).font(font(10.5)).lineLimit(3)
        }
        .padding(8 * unit)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10 * unit, style: .continuous).strokeBorder(.separator))
    }
}

/// The author's profile picture, or until it loads (or without one) their first letter on a colour of their handle:
/// round, or square with rounded corners for an organisation, as X shows them.
struct WorkbenchAvatar: View {
    let author: QueuedPost.Author
    let size: CGFloat

    /// A hue from the seed's characters, the same every launch (unlike hashValue).
    static func hue(_ seed: String) -> Double {
        Double(seed.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 }) / 360
    }

    var body: some View {
        let shape = author.badge == .gold
            ? AnyShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)) : AnyShape(Circle())
        let initial = Text(String(author.name.prefix(1)))
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color(hue: Self.hue(author.handle), saturation: 0.45, brightness: 0.72), in: shape)
        if let avatar = author.avatar, let url = URL(string: avatar) {
            CachedImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { initial }
                .frame(width: size, height: size)
                .clipShape(shape)
        } else {
            initial
        }
    }
}
