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

    private enum CodingKeys: String, CodingKey { case visible, overlay, status, timeline, session, seq, posts }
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
                if let old = cards[first] {
                    for post in old.members where positions[post.path] == first { positions[post.path] = nil }
                }
                cards[first] = card
                for post in card.members { positions[post.path] = first }
            } else {
                cards.append(card)
                for post in card.members { positions[post.path] = cards.count - 1 }
            }
        }
        if cards.count > limit {
            cards.removeFirst(cards.count - limit)
            removed = true
        }
        if removed {
            cards = cards.filter { $0 != nil }
            positions = [:]
            for (index, card) in cards.enumerated() {
                for post in card?.members ?? [] { positions[post.path] = index }
            }
        }
        snapshot = cards.compactMap { $0 }
        return snapshot
    }
}

/// One card: a post, or several connected posts of a thread.
struct FeedCard: Decodable, Equatable, Identifiable {
    let id: String
    let members: [FeedPost]
}

struct FeedPost: Decodable, Equatable, Identifiable {
    struct Author: Decodable, Equatable {
        let name: String
        let handle: String
        let time: String
        let verified: Bool
    }

    struct Media: Decodable, Equatable {
        let url: String
        let aspect: Double
        /// For a video: the file to play (mp4 or HLS), when X's API response had it.
        var src: String?
        /// An animated GIF, which X stores as a silent looping video.
        var gif: Bool?
    }

    struct Link: Decodable, Equatable {
        let image: String?
        let aspect: Double
        let title: String
    }

    struct Quote: Decodable, Equatable {
        let author: Author?
        let avatar: String?
        let text: String
        let photo: Media?
    }

    struct Action: Decodable, Equatable {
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
    let photos: [Media]
    let video: Media?
    let link: Link?
    let quote: Quote?
    let actions: [String: Action]

    var id: String { path }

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
