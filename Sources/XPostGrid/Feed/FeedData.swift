import Foundation

struct Feed: Decodable, Equatable {
    var visible = false
    /// X's composer or a menu is open over the cards.
    var overlay = false
    var status = ""
    var timeline = ""
    /// Changes whenever the page's cards start over (another timeline, a reload).
    var session = ""
    /// The page's number for the message this came in (0 once it has been taken in).
    var seq = 0
    var posts: [FeedCard] = []
    /// The profile whose posts these are, shown in a card of its own above them.
    var profile: ProfileInfo?

    private enum CodingKeys: String, CodingKey { case visible, overlay, status, timeline, session, seq, posts, profile }
}

/// A profile as X's page shows it above its posts.
struct ProfileInfo: Decodable, Equatable {
    struct Item: Decodable, Equatable, Hashable {
        /// category, location, url, birthday, joined or other.
        let kind: String
        let text: String
        /// For a website, X's link to it.
        let url: String
    }

    struct Count: Decodable, Equatable {
        let value: String
        let label: String
    }

    struct Button: Decodable, Equatable {
        /// edit, follow, following or pending.
        let kind: String
        let label: String
    }

    let handle: String
    let name: String
    /// The check mark's colour as "rgb(r, g, b)", empty without one.
    let badge: String
    let avatar: String
    let banner: String
    let bio: String
    let items: [Item]
    /// How many posts, as X words it ("368 帖子").
    let posts: String
    let following: Count?
    let followers: Count?
    /// The people one follows who follow this account, as X words it.
    let known: String
    let followsYou: String
    let button: Button?
}

extension Feed {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        visible = try container.decode(Bool.self, forKey: .visible)
        overlay = try container.decode(Bool.self, forKey: .overlay)
        status = try container.decode(String.self, forKey: .status)
        timeline = try container.decode(String.self, forKey: .timeline)
        session = try container.decodeIfPresent(String.self, forKey: .session) ?? ""
        seq = try container.decodeIfPresent(Int.self, forKey: .seq) ?? 0
        posts = try container.decode([FeedCard].self, forKey: .posts)
        profile = try? container.decodeIfPresent(ProfileInfo.self, forKey: .profile)
    }
}

/// Every card the page has sent on the current timeline, in the order they first arrived. The page sends only
/// cards that are new or changed (and keeps only its latest ones), so all the others are kept here; a card it sends
/// again replaces the one holding any of its posts, in place.
struct FeedArchive {
    private(set) var session = ""
    private var cards: [FeedCard?] = []
    /// The cards as last returned: returned again as long as nothing changes, so the feed compares equal at once.
    private var snapshot: [FeedCard] = []
    private var positions: [String: Int] = [:] // post path -> index in cards
    /// More than a long reading session; past it the oldest cards are dropped.
    private let limit = 3000

    /// Whether the card, or a card holding one of its posts, is already here.
    func holds(_ card: FeedCard) -> Bool {
        card.members.contains { positions[$0.path] != nil }
    }

    mutating func merge(_ incoming: [FeedCard], session: String) -> [FeedCard] {
        if session != self.session {
            self.session = session
            cards = []
            positions = [:]
            snapshot = []
        }
        if incoming.isEmpty { return snapshot }
        var removed = false
        for card in incoming {
            let held = Set(card.members.compactMap { positions[$0.path] }).sorted()
            if let first = held.first {
                // A thread may now join cards that were apart: it takes the place of the first one.
                for index in held.dropFirst() {
                    cards[index] = nil
                    removed = true
                }
                var card = card
                if let old = cards[first] {
                    for post in old.members where positions[post.path] == first { positions[post.path] = nil }
                    let before = Dictionary(old.members.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
                    card.members = card.members.map { post in before[post.path].map(post.keeping) ?? post }
                }
                card.after = nil
                cards[first] = card
                for post in card.members { positions[post.path] = first }
            } else {
                // A new card goes where X has it: after the card before it, or first; one whose neighbour is not
                // here goes at the end.
                var card = card
                let after = card.after
                card.after = nil
                let index: Int
                if let after, after.isEmpty {
                    index = 0
                } else if let after, let previous = positions[after] {
                    index = previous + 1
                } else {
                    index = cards.count
                }
                if index == cards.count {
                    cards.append(card)
                    for post in card.members { positions[post.path] = index }
                } else {
                    cards.insert(card, at: index)
                    reindex()
                }
            }
        }
        if cards.count > limit {
            cards.removeFirst(cards.count - limit)
            removed = true
        }
        if removed {
            cards = cards.filter { $0 != nil }
            reindex()
        }
        snapshot = cards.compactMap { $0 }
        return snapshot
    }

    private mutating func reindex() {
        positions = [:]
        for (index, card) in cards.enumerated() {
            for post in card?.members ?? [] { positions[post.path] = index }
        }
    }
}

/// One card: a post, or several connected posts of a thread.
struct FeedCard: Decodable, Equatable, Identifiable {
    let id: String
    var members: [FeedPost]
    /// As the page sends a card: the card before it in X's order ("" when it is the first), so a new one goes in
    /// its place. Not kept with the card.
    var after: String?
}

struct FeedPost: Codable, Equatable, Identifiable {
    struct Author: Codable, Equatable {
        let name: String
        let handle: String
        let time: String
        let verified: Bool
    }

    struct Media: Codable, Equatable {
        let url: String
        let aspect: Double
        /// For a video: the file to play (mp4 or HLS), when X's API response had it.
        var src: String?
        /// An animated GIF, which X stores as a silent looping video.
        var gif: Bool?
    }

    struct Link: Codable, Equatable {
        let image: String?
        let aspect: Double
        let title: String
        /// For an X article: X's label for it ("文章"), and its opening lines under the title.
        var label: String?
        var excerpt: String?
    }

    struct Quote: Codable, Equatable {
        let author: Author?
        let avatar: String?
        let text: String
        let photo: Media?
    }

    struct Action: Codable, Equatable {
        let count: String
        let active: Bool
    }

    let path: String
    let social: String?
    let author: Author?
    let avatar: String?
    let text: String
    /// The text as [text, link] runs, so mentions, hashtags and URLs can be followed.
    let runs: [[String?]]
    let note: String?
    let showMore: Bool
    var photos: [Media]
    var video: Media?
    var link: Link?
    /// Its text is in another language and its translation is still coming (see timeline.js nativePost).
    var translating: Bool?
    var quote: Quote?
    let actions: [String: Action]

    var id: String { path }

    /// This post read again, with what was read of it before and is missing now: X shows a post's pictures, link
    /// preview and quoted post a moment after the post when it renders it again, and the card would shrink and grow.
    func keeping(_ old: FeedPost) -> FeedPost {
        var post = self
        if post.photos.isEmpty { post.photos = old.photos }
        if post.video == nil { post.video = old.video }
        if post.link == nil { post.link = old.link } else if post.link?.image == nil, let image = old.link?.image,
                                                             let link = post.link {
            post.link = Link(image: image, aspect: old.link?.aspect ?? link.aspect, title: link.title, label: link.label,
                             excerpt: link.excerpt)
        }
        if post.quote == nil { post.quote = old.quote } else if post.quote?.photo == nil, let photo = old.quote?.photo,
                                                               let quote = post.quote {
            post.quote = Quote(author: quote.author, avatar: quote.avatar, text: quote.text, photo: photo)
        }
        return post
    }

    var attributedText: AttributedString {
        var result = AttributedString()
        for run in runs {
            guard let text = run.first ?? nil else { continue }
            var part = AttributedString(text)
            if run.count > 1, let href = run[1], let url = URL(string: href) {
                part.link = url
                part.foregroundColor = .accentColor
            }
            result += part
        }
        return result
    }
}
