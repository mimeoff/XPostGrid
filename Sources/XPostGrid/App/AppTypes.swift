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
}
