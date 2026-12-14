import SwiftUI

/// What the posts scrolled off the top of the workbench add up to: how many of the cards placed, by whom, of what
/// kind, and how they were received (their likes and views as X counted them).
struct WorkbenchStats: Equatable {
    var passed = 0
    var placed = 0
    var queued = 0
    /// The authors passed, the most often first, each once.
    var authors: [QueuedPost.Author] = []
    var authorCount = 0
    var photos = 0
    var videos = 0
    var links = 0
    var quotes = 0
    var texts = 0
    var likes = 0.0
    var views = 0.0

    init() {}

    init(passed posts: [QueuedPost], placed: Int, queued: Int) {
        passed = posts.count
        self.placed = placed
        self.queued = queued
        var counts: [String: (author: QueuedPost.Author, count: Int, first: Int)] = [:]
        for (index, post) in posts.enumerated() {
            let entry = counts[post.author.handle]
            counts[post.author.handle] = (post.author, (entry?.count ?? 0) + 1, entry?.first ?? index)
            switch post.content {
            case .photos: photos += 1
            case .video, .gif: videos += 1
            case .link, .article: links += 1
            case .quote: quotes += 1
            case .none, .poll, .thread: texts += 1
            }
            likes += Self.number(post.likes)
            views += Self.number(post.views)
        }
        authors = counts.values.sorted { ($0.count, -$0.first) > ($1.count, -$1.first) }.map(\.author)
        authorCount = counts.count
    }

    /// A count as X writes it: "1,804", "9.7万", "3亿", "12K", "1.2M".
    static func number(_ text: String) -> Double {
        var digits = text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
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

/// The workbench's bar along the top, in place of the window's toolbar: what the posts scrolled past add up to.
struct WorkbenchStatsBar: View {
    let stats: WorkbenchStats

    var body: some View {
        HStack(spacing: 14) {
            progress
            if stats.passed > 0 {
                divider
                authors
                divider
                kinds
                divider
                reception
            } else {
                Text(L("向下滚动，滑过的帖子会在这里汇总", "Scroll down: the posts you pass add up here"))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 36)
        .glassEffect(.regular, in: .capsule)
        .animation(.smooth(duration: 0.25), value: stats)
        .contentTransition(.numericText())
    }

    private var divider: some View {
        Rectangle().fill(.separator).frame(width: 1, height: 16)
    }

    /// How far down: the posts passed of those placed, as a ring and in numbers.
    private var progress: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: stats.placed == 0 ? 0 : CGFloat(stats.passed) / CGFloat(stats.placed))
                    .stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 16, height: 16)
            (Text(L("已滑过 ", "Passed ")).foregroundStyle(.secondary)
                + Text("\(stats.passed)").fontWeight(.semibold)
                + Text(" / \(stats.placed)").foregroundStyle(.secondary))
            if stats.queued > 0 {
                Text(L("队列 \(stats.queued)", "\(stats.queued) queued"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: .capsule)
            }
        }
        .help(L("滑出屏幕顶部的帖子 / 工作台上的帖子", "Posts scrolled off the top / posts on the workbench"))
    }

    /// Who: the authors passed the most, overlapping, and how many there were.
    private var authors: some View {
        HStack(spacing: 8) {
            HStack(spacing: -7) {
                ForEach(Array(stats.authors.prefix(4).enumerated()), id: \.offset) { index, author in
                    WorkbenchAvatar(author: author, size: 22)
                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                        .zIndex(Double(-index))
                }
            }
            Text(L("\(stats.authorCount) 位作者", "\(stats.authorCount) authors"))
                .foregroundStyle(.secondary)
        }
        .help(stats.authors.prefix(8).map(\.name).joined(separator: "、"))
    }

    /// Of what kind.
    private var kinds: some View {
        HStack(spacing: 12) {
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

    /// How they were received, added up.
    private var reception: some View {
        HStack(spacing: 12) {
            Label(WorkbenchStats.short(stats.likes), systemImage: "heart")
                .labelStyle(StatLabelStyle())
                .help(L("点赞合计", "Likes in all"))
            Label(WorkbenchStats.short(stats.views), systemImage: "chart.bar")
                .labelStyle(StatLabelStyle())
                .help(L("浏览合计", "Views in all"))
        }
    }
}

private struct StatLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(.secondary).imageScale(.small)
            configuration.title
        }
    }
}
