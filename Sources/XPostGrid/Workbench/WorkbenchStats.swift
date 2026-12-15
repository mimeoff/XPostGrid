import SwiftUI

/// What the posts seen on the workbench add up to: how many, by whom, of what kind. A running tally, added to as
/// each card is seen and kept between launches, so it adds up over time without keeping the posts themselves.
struct WorkbenchStats: Codable {
    enum Kind: String, Codable { case photos, videos, links, quotes, texts }

    private struct Tally: Codable {
        let author: QueuedPost.Author
        var count: Int
        /// When the author was first seen (in posts passed), for the order among those seen as often.
        let first: Int
    }

    private(set) var passed = 0
    private(set) var photos = 0
    private(set) var videos = 0
    private(set) var links = 0
    private(set) var quotes = 0
    private(set) var texts = 0
    private var tallies: [String: Tally] = [:]
    /// The handles of the authors seen most often, the most first: the few the bar shows.
    private var top: [String] = []
    private static let topCount = 8

    var authorCount: Int { tallies.count }
    var authors: [QueuedPost.Author] { top.compactMap { tallies[$0]?.author } }

    static func kind(of post: QueuedPost) -> Kind {
        switch post.content {
        case .photos: .photos
        case .video, .gif: .videos
        case .link, .article: .links
        case .quote: .quotes
        case .none, .poll, .thread: .texts
        }
    }

    mutating func add(_ author: QueuedPost.Author, _ kind: Kind) {
        switch kind {
        case .photos: photos += 1
        case .videos: videos += 1
        case .links: links += 1
        case .quotes: quotes += 1
        case .texts: texts += 1
        }
        let handle = author.handle
        var tally = tallies[handle] ?? Tally(author: author, count: 0, first: passed)
        tally.count += 1
        tallies[handle] = tally
        passed += 1
        // Only the few at the top are kept in order, so a card seen costs the same however many authors there are.
        var top = self.top
        if !top.contains(handle) {
            guard top.count < Self.topCount || ranks(handle, above: top[top.count - 1]) else { return }
            top.append(handle)
        }
        top.sort { ranks($0, above: $1) }
        self.top = Array(top.prefix(Self.topCount))
    }

    private func ranks(_ a: String, above b: String) -> Bool {
        guard let x = tallies[a], let y = tallies[b] else { return false }
        return x.count != y.count ? x.count > y.count : x.first < y.first
    }
}

/// What the posts seen add up to, in the window toolbar while the workbench is open; nothing until one is seen.
struct WorkbenchToolbarSummary: View {
    /// The toolbar's two groups: what was seen, and what the account did with the posts.
    enum Part { case seen, interactions }

    @ObservedObject var board: WorkbenchBoard
    let part: Part

    var body: some View {
        Group {
            switch part {
            case .seen: if board.stats.passed > 0 { SeenSummary(stats: board.stats) }
            case .interactions: MyInteractions(liked: board.liked.count, replied: board.replied.count)
            }
        }
        .lineLimit(1)
        .monospacedDigit()
        .font(.callout)
        // Whole, never cut short to "…": the toolbar gives it the room it asks for.
        .fixedSize()
        .padding(.horizontal, 6)
        .animation(.smooth(duration: 0.25), value: [board.stats.passed, board.liked.count, board.replied.count])
        .contentTransition(.numericText())
    }
}

/// What the posts seen were: how many, by whom, of what kind.
struct SeenSummary: View {
    let stats: WorkbenchStats

    var body: some View {
        HStack(spacing: 12) {
            (Text(L("已看过 ", "Seen ")).foregroundStyle(.secondary) + Text("\(stats.passed)").fontWeight(.semibold))
            authors
            Rectangle().fill(.separator).frame(width: 1, height: 14)
            kinds
        }
    }

    private var authors: some View {
        HStack(spacing: 6) {
            HStack(spacing: -7) {
                ForEach(Array(stats.authors.prefix(4).enumerated()), id: \.offset) { index, author in
                    WorkbenchAvatar(author: author, size: 20)
                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                        .zIndex(Double(-index))
                }
            }
            Text(L("\(stats.authorCount) 位作者", "\(stats.authorCount) authors"))
                .foregroundStyle(.secondary)
        }
        .help(stats.authors.prefix(8).map(\.name).joined(separator: "、"))
    }

    private var kinds: some View {
        HStack(spacing: 10) {
            kind("text.alignleft", stats.texts, L("纯文字", "Text"))
            kind("photo", stats.photos, L("图片", "Photos"))
            kind("play.rectangle", stats.videos, L("视频 / GIF", "Videos / GIFs"))
            kind("link", stats.links, L("链接 / 文章", "Links / articles"))
            kind("quote.bubble", stats.quotes, L("引用", "Quotes"))
        }
    }

    @ViewBuilder
    private func kind(_ symbol: String, _ count: Int, _ name: String) -> some View {
        if count > 0 {
            Label("\(count)", systemImage: symbol)
                .labelStyle(StatLabelStyle())
                .help(name)
        }
    }
}

/// What the account did with the posts: how many it liked, how many it replied to, each in its colour.
struct MyInteractions: View {
    let liked: Int
    let replied: Int

    var body: some View {
        HStack(spacing: 14) {
            item("heart.fill", liked, .pink, L("我点赞", "Liked"), L("你点过赞的帖子", "Posts you liked"))
            item("bubble.left.fill", replied, .blue, L("我回复", "Replied"), L("你回复过的帖子", "Posts you replied to"))
        }
    }

    private func item(_ symbol: String, _ count: Int, _ color: Color, _ name: String, _ help: String) -> some View {
        Label {
            HStack(spacing: 4) {
                Text(name).foregroundStyle(.secondary)
                Text("\(count)").fontWeight(.semibold)
            }
        } icon: {
            Image(systemName: symbol)
        }
        .labelStyle(StatLabelStyle(tint: color))
        .help(help)
    }
}

private struct StatLabelStyle: LabelStyle {
    /// The icon's colour; secondary without one.
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary)).imageScale(.small)
            configuration.title
        }
    }
}
