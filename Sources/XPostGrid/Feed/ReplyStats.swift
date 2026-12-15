import SwiftUI

/// What a profile's replies loaded so far add up to, for the strip at the foot of its card on its Replies tab: how
/// many, to how many people (those answered most, first), and how they were received, as X counted it.
struct ReplyStats: Equatable {
    struct Person: Equatable {
        let name: String
        let avatar: String?
    }

    var replies = 0
    var people = 0
    /// The people answered most, the most first.
    var top: [Person] = []
    var received = 0.0
    var reposts = 0.0
    var likes = 0.0
    var views = 0.0

    /// From the cards of a Replies tab: each of the account's posts there that follows another post in its card is
    /// a reply, to that post's author (a reply to itself, in a thread of its own, counts but names no one).
    init(cards: [FeedCard], owner: String) {
        let owner = Self.key(owner)
        var answered: [String: (person: Person, count: Int, first: Int)] = [:]
        for card in cards {
            for (index, post) in card.members.enumerated() where index > 0 && Self.key(post.author?.handle) == owner {
                replies += 1
                received += Self.value(post.actions["reply"])
                reposts += Self.value(post.actions["repost"])
                likes += Self.value(post.actions["like"])
                views += Self.value(post.actions["analytics"])
                let parent = card.members[index - 1]
                let handle = Self.key(parent.author?.handle)
                guard !handle.isEmpty, handle != owner else { continue }
                let entry = answered[handle]
                answered[handle] = (entry?.person ?? Person(name: parent.author?.name ?? handle, avatar: parent.avatar),
                                    (entry?.count ?? 0) + 1, entry?.first ?? replies)
            }
        }
        people = answered.count
        top = answered.values.sorted { ($0.count, -$0.first) > ($1.count, -$1.first) }.prefix(5).map(\.person)
    }

    private static func key(_ handle: String?) -> String {
        (handle ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "@ ")).lowercased()
    }

    /// A count as X writes it: "1,804", "9.7万", "3亿", "12K", "1.2M"; none is 0.
    static func value(_ action: FeedPost.Action?) -> Double {
        var digits = (action?.count ?? "").replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        var factor = 1.0
        for (suffix, value) in [("万", 1e4), ("亿", 1e8), ("K", 1e3), ("k", 1e3), ("M", 1e6), ("B", 1e9)]
        where digits.hasSuffix(suffix) {
            digits.removeLast(suffix.count)
            factor = value
        }
        return (Double(digits) ?? 0) * factor
    }

    /// A total, short: "12.3万" / "123K".
    static func short(_ value: Double) -> String {
        if Locale.current.language.languageCode == .chinese {
            if value >= 1e8 { return String(format: "%.1f亿", value / 1e8) }
            if value >= 1e4 { return String(format: "%.1f万", value / 1e4) }
        } else {
            if value >= 1e6 { return String(format: "%.1fM", value / 1e6) }
            if value >= 1e3 { return String(format: "%.1fK", value / 1e3) }
        }
        return String(Int(value))
    }
}

/// The strip at the foot of a profile's card on its Replies tab: one line, always as tall, so the card keeps its
/// height as more replies come in.
struct ReplyStatsStrip: View {
    let stats: ReplyStats
    /// On the account's own profile: opens its replies tab, the whole analysis.
    var open: (() -> Void)?
    static let height: CGFloat = 44

    var body: some View {
        HStack(spacing: 14) {
            (Text(L("已加载回复 ", "Replies loaded ")).foregroundStyle(.secondary)
                + Text("\(stats.replies)").fontWeight(.semibold))
            if stats.people > 0 { people }
            divider
            item("bubble.left", stats.received, L("收到的回复", "Replies received"))
            item("arrow.2.squarepath", stats.reposts, L("收到的转帖", "Reposts received"))
            item("heart", stats.likes, L("收到的点赞", "Likes received"))
            item("chart.bar", stats.views, L("浏览", "Views"))
            if stats.replies > 0 {
                divider
                (Text(L("平均浏览 ", "Avg. views ")).foregroundStyle(.secondary)
                    + Text(ReplyStats.short(stats.views / Double(stats.replies))).fontWeight(.semibold))
                    .help(L("每条回复的平均浏览", "Average views per reply"))
            }
            Spacer(minLength: 0)
            if let open {
                Button(action: open) {
                    Label(L("回复分析", "Analysis"), systemImage: "chart.pie")
                }
                .buttonStyle(.link)
                .help(L("你回复了谁、多少次，以及回复收到的互动", "Whom you replied to, how often, and how your replies did"))
            }
        }
        .font(.callout)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 20)
        .frame(height: Self.height)
        .overlay(alignment: .top) { Rectangle().fill(.separator).frame(height: 1) }
        .contentTransition(.numericText())
        .animation(.smooth(duration: 0.25), value: stats)
    }

    private var divider: some View {
        Rectangle().fill(.separator).frame(width: 1, height: 14)
    }

    private var people: some View {
        HStack(spacing: 6) {
            HStack(spacing: -7) {
                ForEach(Array(stats.top.enumerated()), id: \.offset) { index, person in
                    Avatar(url: person.avatar, size: 20)
                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                        .zIndex(Double(-index))
                }
            }
            Text(L("回复了 \(stats.people) 人", "to \(stats.people) people"))
                .foregroundStyle(.secondary)
        }
        .help(L("回复最多的：", "Answered most: ") + stats.top.map(\.name).joined(separator: "、"))
    }

    private func item(_ symbol: String, _ value: Double, _ help: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(.secondary).imageScale(.small)
            Text(ReplyStats.short(value)).fontWeight(.semibold)
        }
        .help(help)
    }
}
