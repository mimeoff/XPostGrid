import Foundation

/// A post waiting in the workbench's queue, as sent from the timeline: what X shows of it, by kind.
struct QueuedPost: Identifiable, Equatable {
    struct Author: Equatable {
        let name: String
        let handle: String
        /// X's check mark: blue for a subscriber, gold for an organisation (whose picture X shows square).
        var badge: Badge = .none
        /// The profile picture's address; without one the card shows the name's first letter.
        var avatar: String?
    }

    enum Badge: Equatable { case none, blue, gold }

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
}

extension QueuedPost {
    /// The first line of what the post says, for its card: its text's, or an article's title.
    var firstLine: String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        if !line.isEmpty { return line }
        if case .article(let title, _, _) = content { return title }
        return ""
    }

    /// Made-up posts of every kind X shows, standing in for ones sent from the timeline until posts can be sent from
    /// there. The people and accounts are invented.
    static let samples: [QueuedPost] = [
        QueuedPost(id: "text", author: Author(name: "林舟", handle: "@linzhou_dev", badge: .blue), time: "3分钟",
                   text: "把三个月的周报整理成一张时间线，才发现真正推动进度的只有那几次面对面讨论。",
                   replies: "12", reposts: "31", likes: "230", views: "1.2万"),
        QueuedPost(id: "long", author: Author(name: "阿北", handle: "@abei_notes"), time: "18分钟",
                   text: "读书笔记｜好的工具不是功能多，而是让你少做决定。书里举了一个例子：同一个团队换了一套默认值更合理的工具之后，会议时间少了三分之一，因为很多原本要讨论的事情，工具已经替大家决定好了。我越来越觉得，设计默认值本身就是一种",
                   showMore: true, replies: "8", reposts: "44", likes: "391", views: "2.6万"),
        QueuedPost(id: "photo", author: Author(name: "Mira Chen", handle: "@mirachen", badge: .blue), time: "25分钟",
                   text: "新做的配色方案：浅色和深色各一套，对比度都过了 AA。",
                   content: .photos([""]), replies: "4", reposts: "12", likes: "86", views: "5,310"),
        QueuedPost(id: "photos", author: Author(name: "小满", handle: "@xiaoman_ai"), time: "41分钟",
                   text: "周末去了趟植物园，温室里比外面暖和十度。",
                   content: .photos(Array(repeating: "", count: 4)), replies: "6", reposts: "3", likes: "152", views: "8,904"),
        QueuedPost(id: "video", author: Author(name: "Tom Ridley", handle: "@tridley", badge: .blue), time: "1小时",
                   text: "A 40-second walkthrough of the new layout engine, recorded in one take.",
                   content: .video(duration: "0:42", poster: nil), replies: "19", reposts: "77", likes: "512", views: "4.1万"),
        QueuedPost(id: "gif", author: Author(name: "像素猫", handle: "@pixelcat"), time: "1小时",
                   text: "周五下午五点的我",
                   content: .gif(poster: nil), replies: "23", reposts: "210", likes: "1,804", views: "9.7万"),
        QueuedPost(id: "link", author: Author(name: "开源周刊", handle: "@oss_weekly", badge: .gold), time: "2小时",
                   text: "本周推荐：一个用 Swift 写的轻量级画布库，支持无限缩放和吸附。",
                   content: .link(domain: "github.com", title: "canvas-kit：为 SwiftUI 打造的无限画布", image: nil),
                   replies: "7", reposts: "58", likes: "154", views: "1.9万"),
        QueuedPost(id: "quote", author: Author(name: "设计周报", handle: "@design_weekly", badge: .gold), time: "2小时",
                   text: "这套配色的思路值得一看：先定对比度，再挑色相。",
                   content: .quote(author: Author(name: "Mira Chen", handle: "@mirachen", badge: .blue), time: "25分钟",
                                   text: "新做的配色方案：浅色和深色各一套，对比度都过了 AA。", photo: ""),
                   replies: "2", reposts: "15", likes: "97", views: "7,120"),
        QueuedPost(id: "reply", author: Author(name: "小满", handle: "@xiaoman_ai"), time: "3小时", replyTo: "@linzhou_dev",
                   text: "同感，线上的评论很多，但能拍板的往往是线下那十分钟。",
                   replies: "1", reposts: "0", likes: "26", views: "1,033"),
        QueuedPost(id: "repost", author: Author(name: "城市观察", handle: "@city_watch"), time: "4小时",
                   context: .repost(by: "林舟"),
                   text: "地铁新线今天开通，早高峰换乘站比预想的顺畅。",
                   content: .photos(["", ""]), replies: "41", reposts: "386", likes: "2,410", views: "18万"),
        QueuedPost(id: "poll", author: Author(name: "排版研究所", handle: "@typelab"), time: "5小时",
                   text: "长文阅读，你更习惯哪种行宽？",
                   content: .poll(options: [PollOption(label: "窄（约 30 字）", percent: 22),
                                            PollOption(label: "中（约 40 字）", percent: 51),
                                            PollOption(label: "宽（50 字以上）", percent: 19),
                                            PollOption(label: "无所谓", percent: 8)],
                                  votes: "1,204 票", remaining: "还剩 2 天"),
                   replies: "35", reposts: "12", likes: "88", views: "2.2万"),
        QueuedPost(id: "article", author: Author(name: "阿北", handle: "@abei_notes"), time: "6小时",
                   text: "",
                   content: .article(title: "为什么我把待办清单搬到了画布上",
                                     excerpt: "列表擅长告诉你下一件事是什么，却很难告诉你这些事之间有什么关系。",
                                     cover: nil),
                   replies: "14", reposts: "63", likes: "420", views: "3.3万"),
        QueuedPost(id: "thread", author: Author(name: "Tom Ridley", handle: "@tridley", badge: .blue), time: "8小时",
                   text: "How we cut the layout pass from 40 ms to 4 ms — a thread 🧵",
                   content: .thread(next: "1/ First, measure everything once, then write. Interleaving the two made the browser lay out the page for every post."),
                   replies: "52", reposts: "301", likes: "1,920", views: "11万"),
        QueuedPost(id: "note", author: Author(name: "每日冷知识", handle: "@daily_facts"), time: "9小时",
                   text: "人一生中平均有六个月在等红灯。",
                   note: "这个数字没有可靠来源。按常见的通勤时长估算，结果远小于六个月。",
                   replies: "88", reposts: "140", likes: "903", views: "25万"),
        QueuedPost(id: "ad", author: Author(name: "云笔记", handle: "@cloudnotes_app", badge: .gold), time: "",
                   text: "把灵感放在一处。新用户首月免费。",
                   content: .link(domain: "cloudnotes.example", title: "云笔记：随手记，随处找", image: nil),
                   promoted: true, replies: "3", reposts: "9", likes: "61", views: "40万"),
        QueuedPost(id: "pinned", author: Author(name: "林舟", handle: "@linzhou_dev", badge: .blue), time: "12月1日",
                   context: .pinned,
                   text: "关于我：写代码，偶尔写字。这里记录做工具的过程。",
                   replies: "5", reposts: "11", likes: "140", views: "9,876")
    ]
}

extension QueuedPost {
    /// A post as the timeline's cards read it from X's page (see FeedPost), in the workbench's terms. X's page does
    /// not say what a post replies to, a video's length, a link's site, or which check mark an account has (taken
    /// as blue).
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
                  replies: count("reply"), reposts: count("repost"), likes: count("like"), views: count("analytics"))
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
