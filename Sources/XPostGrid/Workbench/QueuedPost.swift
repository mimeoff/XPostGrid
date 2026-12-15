import Foundation

/// A post waiting in the workbench's queue, as sent from the timeline: what X shows of it, by kind.
struct QueuedPost: Identifiable, Equatable {
    struct Author: Equatable, Codable {
        let name: String
        let handle: String
        /// X's check mark: blue for a subscriber, gold for an organisation (whose picture X shows square).
        var badge: Badge = .none
        /// The profile picture's address; without one the card shows the name's first letter.
        var avatar: String?
    }

    enum Badge: String, Equatable, Codable { case none, blue, gold }

    /// The line X shows above a post.
    enum Context: Equatable {
        case repost(by: String)
        case pinned
        /// X's own words for it, as its page showed them (a post from the timeline).
        case social(String)
    }

    struct PollOption: Equatable {
        let label: String
        let percent: Int
    }

    /// What the post carries under its text.
    enum Content: Equatable {
        case none
        /// Photos (one to four), by address; an empty address is drawn as a made-up picture.
        case photos([String])
        /// A video's length ("" when not known) and its still.
        case video(duration: String, poster: String?)
        case gif(poster: String?)
        /// A link's preview: its picture with the title over it, and where it is from ("" when not known).
        case link(domain: String, title: String, image: String?)
        /// Another post, quoted, with its picture if it has one ("" for a made-up one).
        case quote(author: Author, time: String, text: String, photo: String?)
        case poll(options: [PollOption], votes: String, remaining: String)
        /// An X article: its cover, title and opening lines.
        case article(title: String, excerpt: String, cover: String?)
        /// The next post of a thread by the same author.
        case thread(next: String)
    }

    let id: String
    let author: Author
    /// As X shows it beside the name ("3分钟", "12月10日").
    let time: String
    var context: Context?
    /// The handle the post replies to.
    var replyTo: String?
    let text: String
    /// X cuts a long post off with "显示更多".
    var showMore = false
    var content: Content = .none
    /// Readers' added context (Community Notes).
    var note: String?
    /// An ad: X shows "广告" in place of the time.
    var promoted = false
    let replies: String
    let reposts: String
    let likes: String
    let views: String
    /// The post as X's page sent it, for its buttons (see ActionBar).
    var feed: FeedPost?
    /// The posts after it in the same card of X's timeline (a thread, or replies shown with it), in order: one card
    /// on the workbench, as on the timeline.
    var following: [QueuedPost] = []
    /// How its author stands with the signed-in account, worked out as it is queued (see WorkbenchBoard.tagged),
    /// for its card's tags.
    var relation: WorkbenchBoard.Relation = .unknown

    /// It, or a post following it, is still being translated.
    var translating: Bool { feed?.translating == true || following.contains(where: \.translating) }
}

extension QueuedPost {
    /// The first line of what the post says, for its card: its text's, or an article's title.
    var firstLine: String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        if !line.isEmpty { return line }
        if case .article(let title, _, _) = content { return title }
        return ""
    }
}

extension QueuedPost {
    /// A post as the timeline's cards read it from X's page (see FeedPost), in the workbench's terms. X's page does
    /// not say what a post replies to, a video's length, a link's site, or which check mark an account has (taken
    /// as blue).
    /// One card of X's timeline: its first post, with the rest following it. Nil for a card with no post to show.
    init?(card: FeedCard) {
        let members = card.members.filter { $0.author != nil && !$0.path.isEmpty }
        guard let first = members.first else { return nil }
        self.init(feed: first)
        following = members.dropFirst().map(QueuedPost.init(feed:))
    }

    init(feed post: FeedPost) {
        let author = post.author
        let count = { (action: String) in post.actions[action]?.count ?? "" }
        self.init(id: post.path,
                  author: Author(name: author?.name ?? "", handle: author?.handle ?? "",
                                 badge: author?.verified == true ? .blue : .none, avatar: post.avatar),
                  time: author?.time ?? "",
                  context: post.social.map { .social($0) },
                  text: post.text,
                  showMore: post.showMore,
                  content: Self.content(of: post),
                  replies: count("reply"), reposts: count("repost"), likes: count("like"), views: count("analytics"),
                  feed: post)
    }

    private static func content(of post: FeedPost) -> Content {
        if !post.photos.isEmpty { return .photos(Array(post.photos.prefix(4).map(\.url))) }
        if let video = post.video {
            return video.gif == true ? .gif(poster: video.url) : .video(duration: "", poster: video.url)
        }
        if let link = post.link {
            if link.label != nil { return .article(title: link.title, excerpt: link.excerpt ?? "", cover: link.image) }
            return .link(domain: "", title: link.title, image: link.image)
        }
        if let quote = post.quote {
            let author = Author(name: quote.author?.name ?? "", handle: quote.author?.handle ?? "",
                                badge: quote.author?.verified == true ? .blue : .none, avatar: quote.avatar)
            return .quote(author: author, time: quote.author?.time ?? "", text: quote.text, photo: quote.photo?.url)
        }
        return .none
    }
}
