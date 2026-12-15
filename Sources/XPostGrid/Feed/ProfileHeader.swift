import AppKit
import SwiftUI

/// A profile's own card above its posts, as wide as the columns: the banner, the picture over its lower edge with
/// X's button across from it, then name and handle, bio, details and counts. Its controls are X's own (see
/// ReaderModel.profileAction): the button edits the profile or follows, the counts open the lists of people.
struct ProfileHeaderView: View {
    let profile: ProfileInfo?
    let model: ReaderModel?
    let width: CGFloat
    /// On the Replies tab: what its replies add up to, in a strip at the card's foot.
    var stats: ReplyStats?

    /// From this width the card's parts sit side by side under the banner instead of one under another.
    static let wideWidth: CGFloat = 860

    static func avatarSize(for width: CGFloat) -> CGFloat { width >= wideWidth ? 104 : 96 }

    /// A third of the width, as X's banners are drawn, but a strip on a wide window: the card is as wide as the
    /// columns, and a third of that would push the posts down.
    static func bannerHeight(for width: CGFloat) -> CGFloat {
        width >= wideWidth ? 170 : max(110, min(200, (width / 3).rounded()))
    }

    var body: some View {
        if let profile, let model {
            content(profile, model)
        }
    }

    private func content(_ profile: ProfileInfo, _ model: ReaderModel) -> some View {
        let size = Self.avatarSize(for: width)
        return VStack(alignment: .leading, spacing: 0) {
            banner(profile, model)
            if width >= Self.wideWidth {
                // Side by side: the picture over the banner's edge, who it is, the details and counts, the button.
                HStack(alignment: .top, spacing: 24) {
                    avatar(profile, model, size: size)
                        .padding(.top, -size / 2)
                    identity(profile)
                        .frame(maxWidth: 440, alignment: .leading)
                    facts(profile, model)
                        .frame(maxWidth: 420, alignment: .leading)
                        .padding(.top, 4)
                    Spacer(minLength: 0)
                    if let button = profile.button { profileButton(button, model) }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 16)
            } else {
                HStack(alignment: .bottom, spacing: 12) {
                    avatar(profile, model, size: size)
                    Spacer(minLength: 0)
                    if let button = profile.button {
                        profileButton(button, model)
                            .padding(.bottom, 6)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, -size / 2)
                VStack(alignment: .leading, spacing: 10) {
                    identity(profile)
                    facts(profile, model)
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 16)
            }
            if let stats {
                let own = model.ownHandle?.lowercased() == profile.handle.lowercased()
                ReplyStatsStrip(stats: stats, open: own ? { model.selectTopic(NativeTab.replies.rawValue) } : nil)
            }
        }
        .frame(width: width, alignment: .leading)
        .background(CardSurface())
    }

    private func avatar(_ profile: ProfileInfo, _ model: ReaderModel, size: CGFloat) -> some View {
        Button { model.profileAction("avatar") } label: {
            Avatar(url: profile.avatar.isEmpty ? nil : profile.avatar, size: size)
                .overlay(Circle().strokeBorder(.background, lineWidth: 4))
        }
        .buttonStyle(.plain)
        .help(L("查看头像", "View picture"))
    }

    private func banner(_ profile: ProfileInfo, _ model: ReaderModel) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: CardArt.radius, topTrailingRadius: CardArt.radius,
                                           style: .continuous)
        return Button { model.profileAction("banner") } label: {
            CachedImage(url: URL(string: profile.banner)) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                LinearGradient(colors: [.accentColor.opacity(0.35), .accentColor.opacity(0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .frame(width: width, height: Self.bannerHeight(for: width))
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(profile.banner.isEmpty)
        .accessibilityLabel(L("横幅", "Banner"))
    }

    @ViewBuilder
    private func profileButton(_ button: ProfileInfo.Button, _ model: ReaderModel) -> some View {
        let label = Text(button.label).font(.callout.weight(.semibold)).padding(.horizontal, 6)
        if button.kind == "follow" {
            Button { model.profileAction("button") } label: { label }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
        } else {
            Button { model.profileAction("button") } label: { label }
                .buttonStyle(.glass)
                .controlSize(.large)
        }
    }

    /// Name, handle and bio.
    private func identity(_ profile: ProfileInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(profile.name)
                        .font(.title2.weight(.heavy))
                        .lineLimit(2)
                    if let color = Self.color(css: profile.badge) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title3)
                            .foregroundStyle(color)
                            .accessibilityLabel(L("已认证", "Verified"))
                    }
                }
                HStack(spacing: 8) {
                    Text("@" + profile.handle)
                    if !profile.followsYou.isEmpty {
                        Text(profile.followsYou)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: .rect(cornerRadius: 4))
                    }
                    if !profile.posts.isEmpty {
                        Text("· " + profile.posts)
                    }
                }
                .foregroundStyle(.secondary)
            }
            .textSelection(.enabled)

            if !profile.bio.isEmpty {
                Text(profile.bio)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    /// The details (work, place, website, birthday, joined), the counts and the people one follows who follow it.
    private func facts(_ profile: ProfileInfo, _ model: ReaderModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !profile.items.isEmpty {
                WrapLayout(spacing: 14, lineSpacing: 6) {
                    ForEach(profile.items, id: \.self) { item in
                        detail(item, model)
                    }
                }
                .font(.callout)
            }

            if profile.following != nil || profile.followers != nil {
                HStack(spacing: 18) {
                    if let following = profile.following { count(following, action: "following", model) }
                    if let followers = profile.followers { count(followers, action: "followers", model) }
                }
            }

            if !profile.known.isEmpty {
                Button { model.profileAction("known") } label: {
                    Text(profile.known)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func detail(_ item: ProfileInfo.Item, _ model: ReaderModel) -> some View {
        let label = Label(item.text, systemImage: Self.symbol(item.kind)).lineLimit(1)
        if item.kind == "url", let url = URL(string: item.url), url.scheme == "https" {
            Button { model.open(url) } label: { label.foregroundStyle(.tint) }
                .buttonStyle(.plain)
                .help(item.text)
        } else {
            label.foregroundStyle(.secondary)
        }
    }

    private func count(_ count: ProfileInfo.Count, action: String, _ model: ReaderModel) -> some View {
        Button { model.profileAction(action) } label: {
            HStack(spacing: 4) {
                Text(count.value).fontWeight(.bold)
                Text(count.label).foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .buttonStyle(.plain)
    }

    private static func symbol(_ kind: String) -> String {
        switch kind {
        case "category": return "briefcase"
        case "location": return "mappin.and.ellipse"
        case "url": return "link"
        case "birthday": return "gift"
        case "joined": return "calendar"
        default: return "info.circle"
        }
    }

    /// "rgb(r, g, b)" as X writes its colours.
    static func color(css: String) -> Color? {
        let parts = css.split(whereSeparator: { !$0.isNumber && $0 != "." }).compactMap { Double($0) }
        guard parts.count >= 3 else { return nil }
        return Color(red: parts[0] / 255, green: parts[1] / 255, blue: parts[2] / 255)
    }
}

/// Lays its views out in lines, going on to the next line when one is full.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: min(width, proposal.width ?? width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        var current: (indices: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let itemWidth = min(size.width, width)
            let needed = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = ([index], itemWidth, size.height)
            } else {
                current = (current.indices + [index], needed, max(current.height, size.height))
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

/// The collection view's element for the profile card, above the columns.
final class ProfileHeaderElement: NSView, NSCollectionViewElement {
    static let kind = "ProfileHeader"
    static let identifier = NSUserInterfaceItemIdentifier("profileHeader")
    private let host = NSHostingView(rootView: ProfileHeaderView(profile: nil, model: nil, width: 0))
    private var profile: ProfileInfo?
    private var stats: ReplyStats?
    private weak var model: ReaderModel?

    override init(frame: NSRect) {
        super.init(frame: frame)
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.autoresizingMask = [.width, .height]
        host.frame = bounds
        addSubview(host)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The layout gives the card its place: at a new width (the window resized) it is drawn again for it.
    func apply(_ layoutAttributes: NSCollectionViewLayoutAttributes) {
        guard let model else { return }
        show(profile, stats: stats, model: model, width: layoutAttributes.frame.width)
    }

    func show(_ profile: ProfileInfo?, stats: ReplyStats?, model: ReaderModel, width: CGFloat) {
        self.profile = profile
        self.stats = stats
        self.model = model
        let view = ProfileHeaderView(profile: profile, model: model, width: width, stats: stats)
        guard view.profile != host.rootView.profile || view.width != host.rootView.width
            || view.stats != host.rootView.stats else { return }
        host.rootView = view
    }
}

/// Works out the profile card's height at a width, with an offscreen copy of it.
@MainActor
final class ProfileHeaderMeasurer {
    private let host = NSHostingController(rootView: ProfileHeaderView(profile: nil, model: nil, width: 0))
    private var last: (profile: ProfileInfo, width: CGFloat, strip: Bool, height: CGFloat)?

    init() { host.sizingOptions = [] }

    /// With `strip`, the Replies tab's stats strip is under it (always one height, whatever it says).
    func height(of profile: ProfileInfo, strip: Bool, model: ReaderModel, width: CGFloat) -> CGFloat {
        if let last, last.profile == profile, last.width == width, last.strip == strip { return last.height }
        host.rootView = ProfileHeaderView(profile: profile, model: model, width: width,
                                          stats: strip ? ReplyStats(cards: [], owner: "") : nil)
        let height = ceil(host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        host.rootView = ProfileHeaderView(profile: nil, model: nil, width: 0)
        last = (profile, width, strip, height)
        return height
    }
}
