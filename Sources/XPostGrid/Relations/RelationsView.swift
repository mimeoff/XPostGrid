import SwiftUI

/// Which people of the record a list shows.
enum RelationCategory: String, CaseIterable, Identifiable {
    case mutual, fans, notBack, verified, followers, following, changes

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mutual: L("互相关注", "Mutuals")
        case .fans: L("关注我、未回关", "Not followed back")
        case .notBack: L("我关注、未回关我", "Not following back")
        case .verified: L("认证关注者", "Verified followers")
        case .followers: L("全部关注者", "All followers")
        case .following: L("全部正在关注", "All following")
        case .changes: L("最近变化", "Recent changes")
        }
    }

    func includes(_ person: RelationPerson, since: Date) -> Bool {
        switch self {
        case .mutual: person.mutual
        case .fans: person.followsMe && !person.iFollow
        case .notBack: person.iFollow && !person.followsMe
        case .verified: person.followsMe && person.blue
        case .followers: person.followsMe
        case .following: person.iFollow
        case .changes: RelationsView.change(of: person, since: since) != nil
        }
    }
}

enum RelationSort: String, CaseIterable, Identifiable {
    case recent, followers, name
    var id: String { rawValue }
    var label: String {
        switch self {
        case .recent: L("最近收录", "Recently recorded")
        case .followers: L("粉丝数", "Followers")
        case .name: L("名字", "Name")
        }
    }
}

/// The relations tab of the signed-in account's own profile: what the app has recorded of its followers and
/// following (RelationStore), counted, sorted into mutuals, followers not followed back and so on, and searchable.
struct RelationsView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var store: RelationStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var category: RelationCategory = .mutual
    @State private var sort: RelationSort = .recent
    @State private var search = ""
    @State private var people: [RelationPerson] = []
    @State private var summary = RelationSummary()
    @State private var confirmingClear = false

    /// How far back "recent changes" go.
    private static var changesSince: Date { Date().addingTimeInterval(-30 * 86400) }

    /// A new follower, or one who left, within the time; nil for neither.
    static func change(of person: RelationPerson, since: Date) -> (left: Bool, at: Date)? {
        if person.followsMe, let arrived = person.arrived, arrived > since { return (false, arrived) }
        if !person.followsMe, let left = person.leftAt, left > since { return (true, left) }
        return nil
    }

    private var shown: [RelationPerson] {
        let since = Self.changesSince
        let words = search.trimmingCharacters(in: .whitespaces).lowercased()
        let list = people.filter { person in
            category.includes(person, since: since) && (words.isEmpty
                || person.name.lowercased().contains(words) || person.handle.lowercased().contains(words)
                || person.bio.lowercased().contains(words))
        }
        if category == .changes {
            return list.sorted { (Self.change(of: $0, since: since)?.at ?? .distantPast) > (Self.change(of: $1, since: since)?.at ?? .distantPast) }
        }
        switch sort {
        case .recent: return list.sorted { ($0.arrived ?? $0.firstSeen) > ($1.arrived ?? $1.firstSeen) }
        case .followers: return list.sorted { ($0.followers ?? 0) > ($1.followers ?? 0) }
        case .name: return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    var body: some View {
        let list = shown
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                tiles
                controls(count: list.count)
                if people.isEmpty {
                    ContentUnavailableView {
                        Label(L("还没有记录", "Nothing recorded yet"), systemImage: "person.2")
                    } description: {
                        Text(L("打开你的关注者和正在关注列表，往下滚动，看到的人会记在这台 Mac 上。",
                               "Open your followers and following and scroll down them: the people shown are recorded on this Mac."))
                    }
                    .padding(.top, 40)
                } else if list.isEmpty {
                    Text(L("没有符合的人", "No one here"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 290, maximum: 440), spacing: 14)], spacing: 14) {
                        ForEach(list) { person in
                            RelationCard(person: person, change: category == .changes
                                         ? Self.change(of: person, since: Self.changesSince) : nil) {
                                model.openProfile(person.handle)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: 1500)
            .frame(maxWidth: .infinity)
        }
        .background(backdrop)
        .task(id: "\(store.revision) \(model.ownHandle ?? "")") { reload() }
        .confirmationDialog(L("清除本机记录的关注者和正在关注？", "Clear the followers and following recorded on this Mac?"),
                            isPresented: $confirmingClear) {
            Button(L("清除", "Clear"), role: .destructive) {
                if let handle = model.ownHandle { store.clear(handle: handle) }
            }
        } message: {
            Text(L("只删除这台 Mac 上的记录，X 上的关注关系不受影响。", "Only the record on this Mac goes; nothing changes on X."))
        }
    }

    private func reload() {
        guard let handle = model.ownHandle else { return }
        people = store.people(handle: handle)
        summary = store.summary(handle: handle, people: people)
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("关系", "Relations"))
                    .font(.largeTitle.weight(.semibold))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button(L("打开关注者列表", "Open followers")) { model.openOwnList("followers") }
                Button(L("打开认证关注者列表", "Open verified followers")) { model.openOwnList("verified_followers") }
                Button(L("打开正在关注列表", "Open following")) { model.openOwnList("following") }
                Divider()
                Button(L("清除本机记录…", "Clear the record…"), role: .destructive) { confirmingClear = true }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuIndicator(.hidden)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .fixedSize()
            .help(L("更多", "More"))
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let handle = model.ownHandle { parts.append("@" + handle) }
        parts.append(coverage(L("关注者", "followers"), summary.followers, summary.xFollowers))
        parts.append(coverage(L("正在关注", "following"), summary.following, summary.xFollowing))
        if let updated = summary.updated {
            parts.append(L("更新于 ", "updated ") + updated.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: " · ")
    }

    private func coverage(_ label: String, _ recorded: Int, _ total: Int?) -> String {
        guard let total else { return L("已收录 \(recorded) 位\(label)", "\(recorded) \(label) recorded") }
        return L("已收录 \(label) \(recorded) / \(total)", "\(recorded) of \(total) \(label) recorded")
    }

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: 12)], spacing: 12) {
            tile(L("关注者", "Followers"), summary.followers, of: summary.xFollowers, .followers)
            tile(L("正在关注", "Following"), summary.following, of: summary.xFollowing, .following)
            tile(L("互相关注", "Mutuals"), summary.mutual, .mutual)
            tile(L("认证关注者", "Verified followers"), summary.verifiedFollowers, .verified)
            tile(L("关注我、未回关", "Not followed back"), summary.fans, .fans)
            tile(L("我关注、未回关我", "Not following back"), summary.notBack, .notBack)
            tile(L("7 天内新关注", "New in 7 days"), summary.arrivedRecently, .changes)
            tile(L("7 天内取关", "Left in 7 days"), summary.leftRecently, .changes)
        }
    }

    private func tile(_ title: String, _ value: Int, of total: Int? = nil, _ target: RelationCategory) -> some View {
        Button {
            withAnimation(.smooth(duration: 0.2)) { category = target }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value, format: .number)
                        .font(.title.weight(.semibold).monospacedDigit())
                    if let total {
                        Text("/ " + total.formatted(.number))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background { CardSurface() }
            .overlay {
                if category == target {
                    RoundedRectangle(cornerRadius: CardArt.radius, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func controls(count: Int) -> some View {
        HStack(spacing: 12) {
            Picker(L("分类", "Category"), selection: $category) {
                ForEach(RelationCategory.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Text(L("\(count) 人", "\(count) people"))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer()
            TextField(L("搜索名字、账号或简介", "Search names, handles or bios"), text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 260)
            Picker(L("排序", "Sort"), selection: $sort) {
                ForEach(RelationSort.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(category == .changes)
        }
    }

    /// As under the native cards (NativeFeedView).
    private var backdrop: some View {
        let dark = colorScheme == .dark
        return ZStack {
            (dark ? Color(red: 0.067, green: 0.071, blue: 0.082) : Color(red: 0.941, green: 0.945, blue: 0.957))
            LinearGradient(colors: [Color.blue.opacity(dark ? 0.07 : 0.05), .clear], startPoint: .top, endPoint: .center)
        }
        .ignoresSafeArea()
    }
}

/// A person in the relations tab: picture, name, check mark, handle, how they are tied to the account, bio.
private struct RelationCard: View {
    let person: RelationPerson
    let change: (left: Bool, at: Date)?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                Avatar(url: person.avatar.isEmpty ? nil : person.avatar, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(person.name.isEmpty ? person.handle : person.name)
                            .font(.headline)
                            .lineLimit(1)
                        if person.blue || person.verified {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(person.verified && !person.blue ? Color.yellow : Color.blue)
                                .font(.caption)
                        }
                        if person.protected {
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.secondary)
                                .font(.caption2)
                        }
                    }
                    HStack(spacing: 6) {
                        Text("@" + person.handle)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        tag
                    }
                    .font(.callout)
                    if !person.bio.isEmpty {
                        Text(person.bio)
                            .font(.callout)
                            .lineLimit(2)
                            .foregroundStyle(.primary.opacity(0.85))
                    }
                    if let followers = person.followers {
                        Text(L("\(followers.formatted(.number.notation(.compactName))) 关注者",
                               "\(followers.formatted(.number.notation(.compactName))) followers"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { CardSurface() }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(L("打开 @\(person.handle) 的主页", "Open @\(person.handle)'s profile"))
    }

    @ViewBuilder private var tag: some View {
        if let change {
            badge((change.left ? L("已取关 ", "Left ") : L("新关注 ", "New ")) + change.at.formatted(.relative(presentation: .named)),
                  change.left ? .red : .green)
        } else if person.mutual {
            badge(L("互相关注", "Mutual"), .green)
        } else if person.followsMe {
            badge(L("关注了你", "Follows you"), .blue)
        } else if person.iFollow {
            badge(L("未回关你", "Not following back"), .orange)
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(color.opacity(0.15), in: .capsule)
            .foregroundStyle(color)
            .lineLimit(1)
    }
}
