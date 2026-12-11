import Foundation

struct Feed: Decodable, Equatable {
    var visible = false
    /// X's composer or a menu is open over the cards.
    var overlay = false
    var status = ""
    var timeline = ""
    var posts: [FeedCard] = []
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
