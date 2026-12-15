import AppKit

enum Destination: String, CaseIterable, Identifiable {
    case home, explore, notifications, messages, bookmarks, lists, profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: L("首页", "Home")
        case .explore: L("探索", "Explore")
        case .notifications: L("通知", "Notifications")
        case .messages: L("私信", "Messages")
        case .bookmarks: L("书签", "Bookmarks")
        case .lists: L("列表", "Lists")
        case .profile: L("个人资料", "Profile")
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .explore: "magnifyingglass"
        case .notifications: "bell"
        case .messages: "envelope"
        case .bookmarks: "bookmark"
        case .lists: "list.bullet.rectangle"
        case .profile: "person"
        }
    }

    /// The paths X's own navigation may link to for it, newest first (X's messages became its chat).
    var paths: [String] {
        switch self {
        case .messages: ["/i/chat", "/messages"]
        default: url.map { [$0.path] } ?? []
        }
    }

    /// Profile has no fixed URL; the page clicks X's own profile link instead.
    var url: URL? {
        switch self {
        case .home: URL(string: "https://x.com/home")
        case .explore: URL(string: "https://x.com/explore")
        case .notifications: URL(string: "https://x.com/notifications")
        case .messages: URL(string: "https://x.com/messages")
        case .bookmarks: URL(string: "https://x.com/i/bookmarks")
        case .lists: URL(string: "https://x.com/i/lists")
        case .profile: nil
        }
    }
}

/// An item of X's own left navigation, mirrored in the sidebar.
struct NavItem: Identifiable, Equatable {
    let label: String
    /// The item's path on X ("/home", "/i/chat", or the signed-in account's "/name" for the profile).
    let path: String
    /// The unread count X shows on it, if any.
    let badge: String
    let profile: Bool

    var id: String { path }

    /// Whether the page at `path` belongs to this item (a conversation in chat, a tab of the notifications).
    func contains(_ path: String) -> Bool {
        !self.path.isEmpty && (path == self.path || path.hasPrefix(self.path + "/"))
    }

    var symbol: String {
        if profile { return "person" }
        let symbols: [(String, String)] = [
            ("/home", "house"), ("/explore", "magnifyingglass"), ("/notifications", "bell"),
            ("/i/connect_people", "person.badge.plus"), ("/i/chat", "bubble.left"), ("/messages", "envelope"),
            ("/i/calls", "phone"), ("/i/grok", "slash.circle"), ("/i/premium", "checkmark.seal"),
            ("/i/verified-choose", "checkmark.seal"), ("/i/money", "dollarsign.circle"), ("/i/history", "bookmark"),
            ("/i/bookmarks", "bookmark"), ("/i/lists", "list.bullet.rectangle"), ("/i/communities", "person.3"),
            ("/i/jf/creators/studio", "chart.bar"), ("/compose/articles", "doc.text"), ("/i/jobs", "briefcase")
        ]
        return symbols.first { contains($0.0) || path.hasPrefix($0.0) }?.1 ?? "circle"
    }

    /// X's people to follow, added to the sidebar when X's navigation leaves it out.
    static let whoToFollow = NavItem(label: L("推荐关注", "Who to follow"), path: "/i/connect_people", badge: "",
                                     profile: false)

    /// The sidebar before X's navigation has been read (or when X is not signed in).
    static let fallback: [NavItem] = Destination.allCases.map { destination in
        NavItem(label: destination.title, path: destination.url?.path ?? "", badge: "", profile: destination == .profile)
    }
}

enum Theme: String {
    case light, dark
    /// Follows the system appearance, including its automatic light/dark schedule.
    case system

    /// nil lets the app, and with it the web pages' prefers-color-scheme, follow the system.
    var appearance: NSAppearance? {
        switch self {
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        case .system: nil
        }
    }
}

/// A tab of the app's own, added after X's topics in the toolbar and shown over X's page.
enum NativeTab: String {
    case relations = "native:relations"
    case replies = "native:replies"
    case workbench = "native:workbench"

    var label: String {
        switch self {
        case .relations: L("关系", "Relations")
        case .replies: L("回复分析", "Replies")
        case .workbench: L("流", "Stream")
        }
    }

    var description: String {
        switch self {
        case .relations: L("关注者、正在关注、互相关注的统计和分类", "Followers, following and mutuals, counted and sorted")
        case .replies: L("你回复了谁、多少次，以及回复收到的互动", "Whom you replied to, how often, and how your replies did")
        case .workbench: L("首页时间线和通知，逐张铺开", "Your home timeline and notifications, laid out card by card")
        }
    }
}

struct Topic: Identifiable, Equatable {
    let id: String
    let label: String
    let selected: Bool
    let group: String?
    let description: String?
}

struct PostRequest: Identifiable {
    let id: String
    let url: URL
    /// The page the sheet shows it in: one of its own, or one kept started for posts or for replies (see
    /// ReaderModel.postPage and replyPage).
    var page: PostPage.Kind = .fresh
    /// The pictures of the post it is about (its photos, a video's still), for X's composer, which shows a post
    /// replied to as text with a pic.x.com link in their place (see PostPage.replyMedia).
    var media: [String] = []

    /// X's reply composer.
    var reply: Bool { page == .reply }
}
