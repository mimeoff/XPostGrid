import AppKit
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

/// The three ways someone is tied to the account, each with its own colour wherever it shows (the composition bar,
/// its legend, a person's card): a validated categorical set (aqua, blue, orange), stepped for each mode.
enum RelationTie: CaseIterable {
    case fan, mutual, notBack

    var label: String {
        switch self {
        case .fan: L("只关注我", "Follow only you")
        case .mutual: L("互相关注", "Mutual")
        case .notBack: L("我单向关注", "Only you follow")
        }
    }

    /// What a person's card says about them.
    var cardLabel: String {
        switch self {
        case .fan: L("关注了你", "Follows you")
        case .mutual: L("互相关注", "Mutual")
        case .notBack: L("未回关你", "Doesn't follow you")
        }
    }

    var category: RelationCategory {
        switch self {
        case .fan: .fans
        case .mutual: .mutual
        case .notBack: .notBack
        }
    }

    func color(dark: Bool) -> Color {
        switch self {
        case .fan: dark ? Color(hex: 0x00A888) : Color(hex: 0x00B894)
        case .mutual: dark ? Color(hex: 0x338CED) : Color(hex: 0x257DE0)
        case .notBack: dark ? Color(hex: 0xE76624) : Color(hex: 0xF47230)
        }
    }

    /// Text printed on the colour: white where it reads, near-black on the lighter fills.
    var ink: Color { self == .mutual ? .white : Color(hex: 0x191919) }

    init?(_ person: RelationPerson) {
        if person.mutual { self = .mutual } else if person.followsMe { self = .fan } else if person.iFollow { self = .notBack } else { return nil }
    }
}

/// People by how many follow them, in ordered bands.
enum FollowerBand: Int, CaseIterable, Identifiable {
    case under100, hundreds, thousands, tenThousands, hundredThousands
    var id: Int { rawValue }

    var label: String {
        switch self {
        case .under100: L("100 以下", "Under 100")
        case .hundreds: "100 – 1000"
        case .thousands: L("1000 – 1 万", "1K – 10K")
        case .tenThousands: L("1 万 – 10 万", "10K – 100K")
        case .hundredThousands: L("10 万以上", "100K and up")
        }
    }

    init(_ followers: Int) {
        switch followers {
        case ..<100: self = .under100
        case ..<1000: self = .hundreds
        case ..<10_000: self = .thousands
        case ..<100_000: self = .tenThousands
        default: self = .hundredThousands
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// The relations tab of the signed-in account's own profile: what the app has recorded of its followers and
/// following (RelationStore). An overview beside the list says how the people split (only following you, mutual,
/// only followed by you), how much of X's counts the record covers, a few ratios and how big the accounts are;
/// every part of it picks the people the list shows. The list keeps its filters at the top while it scrolls.
struct RelationsView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var store: RelationStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var category: RelationCategory = .mutual
    @State private var band: FollowerBand?
    @State private var sort: RelationSort = .recent
    @State private var search = ""
    @State private var people: [RelationPerson] = []
    @State private var summary = RelationSummary()
    @State private var confirmingClear = false
    @State private var width: CGFloat = 1400

    private var dark: Bool { colorScheme == .dark }
    /// The overview beside the list; under it when the window is narrow.
    private var wide: Bool { width >= 1040 }

    /// How far back "recent changes" go.
    private static var changesSince: Date { Date().addingTimeInterval(-30 * 86400) }

    /// A new follower, or one who left, within the time; nil for neither.
    static func change(of person: RelationPerson, since: Date) -> (left: Bool, at: Date)? {
        if person.followsMe, let arrived = person.arrived, arrived > since { return (false, arrived) }
        if !person.followsMe, let left = person.leftAt, left > since { return (true, left) }
        return nil
    }

    /// The people of the chosen category, before the size band and the search.
    private var inCategory: [RelationPerson] {
        let since = Self.changesSince
        return people.filter { category.includes($0, since: since) }
    }

    private func shown(_ base: [RelationPerson]) -> [RelationPerson] {
        let since = Self.changesSince
        let words = search.trimmingCharacters(in: .whitespaces).lowercased()
        let list = base.filter { person in
            (band == nil || person.followers.map(FollowerBand.init) == band) && (words.isEmpty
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
        let base = inCategory
        let list = shown(base)
        Group {
            if wide {
                HStack(alignment: .top, spacing: 0) {
                    ScrollView {
                        overview(base)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 18)
                    }
                    .frame(width: 380)
                    .scrollIndicators(.never)
                    Divider()
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                            Section {
                                cards(list)
                            } header: {
                                filters(count: list.count)
                            }
                        }
                        .padding(.horizontal, 22)
                        .padding(.bottom, 20)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        overview(base)
                        LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                            Section {
                                cards(list)
                            } header: {
                                filters(count: list.count)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 18)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(backdrop)
        .task(id: "\(store.revision) \(model.ownHandle ?? "")") { reload() }
        .onChange(of: category) { band = nil }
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

    private func choose(_ target: RelationCategory) {
        withAnimation(.smooth(duration: 0.2)) {
            category = target
            band = nil
        }
    }

    // MARK: Overview

    private func overview(_ base: [RelationPerson]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if people.isEmpty {
                fillHint(L("还没有记录。打开你的关注者和正在关注列表往下滚动，看到的人会记在这台 Mac 上。",
                           "Nothing recorded yet. Open your followers and following and scroll down them: the people shown are recorded on this Mac."))
            } else {
                composition
                coverage
                ratios
                distribution(base)
                changes
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("关系", "Relations"))
                    .font(.largeTitle.weight(.semibold))
                Text([model.ownHandle.map { "@" + $0 },
                      summary.updated.map { L("更新于 ", "Updated ") + $0.formatted(.relative(presentation: .named)) }]
                    .compactMap { $0 }.joined(separator: " · "))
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

    /// Everyone tied to the account, split three ways: one tall bar, its parts' counts on them, names in a legend.
    private var composition: some View {
        let parts: [(RelationTie, Int)] = [(.fan, summary.fans), (.mutual, summary.mutual), (.notBack, summary.notBack)]
        let total = max(parts.reduce(0) { $0 + $1.1 }, 1)
        return Panel(title: L("关注关系构成", "How you're connected"),
                     note: L("共 \(total) 人", "\(total) people")) {
            GeometryReader { geometry in
                let gaps = CGFloat(parts.filter { $0.1 > 0 }.count - 1) * 2
                HStack(spacing: 2) {
                    ForEach(parts, id: \.0) { tie, count in
                        if count > 0 {
                            let blockWidth = (geometry.size.width - gaps) * CGFloat(count) / CGFloat(total)
                            Button { choose(tie.category) } label: {
                                // The parts not chosen recede; their counts stay readable.
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(tie.color(dark: dark)
                                        .opacity(category == tie.category || ![.fans, .mutual, .notBack].contains(category) ? 1 : 0.55))
                                    .overlay(alignment: .leading) {
                                        if blockWidth > 34 {
                                            Text(count, format: .number)
                                                .font(.callout.weight(.semibold))
                                                .foregroundStyle(tie.ink)
                                                .padding(.leading, 8)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .frame(width: blockWidth)
                            .help("\(tie.label)：\(count) · \(percent(count, total))")
                        }
                    }
                }
            }
            .frame(height: 28)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(parts, id: \.0) { tie, count in
                    Button { choose(tie.category) } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(tie.color(dark: dark)).frame(width: 10, height: 10)
                            Text(tie.label)
                            Spacer()
                            Text(count, format: .number).monospacedDigit()
                            Text(percent(count, total))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 44, alignment: .trailing)
                        }
                        .font(.callout)
                        .padding(.vertical, 3)
                        .padding(.horizontal, 6)
                        .background(category == tie.category ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
        }
    }

    /// How much of X's own counts the record has.
    private var coverage: some View {
        HStack(spacing: 12) {
            coverageTile(L("关注者", "Followers"), summary.followers, summary.xFollowers, .followers, list: "followers")
            coverageTile(L("正在关注", "Following"), summary.following, summary.xFollowing, .following, list: "following")
        }
    }

    private func coverageTile(_ title: String, _ recorded: Int, _ total: Int?, _ target: RelationCategory,
                              list: String) -> some View {
        Button { choose(target) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.callout).foregroundStyle(.secondary)
                Text(recorded, format: .number).font(.title.weight(.semibold))
                if let total, total > 0 {
                    Meter(value: Double(recorded) / Double(total), color: RelationTie.mutual.color(dark: dark))
                    Text(recorded >= total ? L("已全部收录", "All recorded")
                         : L("已收录 \(percent(recorded, total)) · 共 \(total)", "\(percent(recorded, total)) of \(total)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background { CardSurface() }
            .overlay { selection(category == target) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L("打开列表以补全", "Open the list to fill in")) { model.openOwnList(list) }
        }
        .help(total.map { recorded < $0 ? L("还差 \($0 - recorded) 人：打开列表往下滚动即可补全（右键）",
                                           "\($0 - recorded) to go: open the list and scroll it (right-click)") : title } ?? title)
    }

    /// Ratios, each against its own whole.
    private var ratios: some View {
        Panel(title: L("比例", "Ratios"), note: nil) {
            VStack(alignment: .leading, spacing: 12) {
                ratio(L("我关注的人回关我", "Of those you follow, follow you"), summary.mutual, summary.following, .mutual)
                ratio(L("关注我的人我回关", "Of your followers, you follow"), summary.mutual, summary.followers, .mutual)
                ratio(L("关注者中已认证", "Of your followers, verified"), summary.verifiedFollowers, summary.followers, .verified)
            }
        }
    }

    private func ratio(_ title: String, _ part: Int, _ whole: Int, _ target: RelationCategory) -> some View {
        Button { choose(target) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).font(.callout)
                    Spacer()
                    Text(percent(part, whole)).font(.callout.weight(.semibold)).monospacedDigit()
                }
                Meter(value: whole > 0 ? Double(part) / Double(whole) : 0, color: RelationTie.mutual.color(dark: dark))
                Text("\(part) / \(whole)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// How big the accounts of the chosen category are: one bar per band, in the bands' order; a bar picks its band.
    private func distribution(_ base: [RelationPerson]) -> some View {
        let counts = FollowerBand.allCases.map { band in (band, base.filter { $0.followers.map(FollowerBand.init) == band }.count) }
        let most = max(counts.map(\.1).max() ?? 0, 1)
        return Panel(title: L("粉丝量分布", "By follower count"), note: category.label) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(counts, id: \.0) { item, count in
                    Button {
                        withAnimation(.smooth(duration: 0.2)) { band = band == item ? nil : item }
                    } label: {
                        HStack(spacing: 10) {
                            Text(item.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 84, alignment: .leading)
                            GeometryReader { geometry in
                                UnevenRoundedRectangle(cornerRadii: .init(topLeading: 0, bottomLeading: 0,
                                                                          bottomTrailing: 4, topTrailing: 4))
                                    .fill(RelationTie.mutual.color(dark: dark))
                                    .opacity(band == nil || band == item ? 1 : 0.35)
                                    .frame(width: count == 0 ? 0 : max(3, geometry.size.width * CGFloat(count) / CGFloat(most)))
                                    .frame(maxHeight: .infinity)
                            }
                            .frame(height: 14)
                            Text(count, format: .number)
                                .font(.caption)
                                .monospacedDigit()
                                .frame(width: 34, alignment: .trailing)
                        }
                        .padding(.vertical, 2)
                        .padding(.horizontal, 4)
                        .background(band == item ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("\(item.label)：\(count) · \(percent(count, base.count))")
                }
            }
        }
    }

    private var changes: some View {
        Button { choose(.changes) } label: {
            HStack(spacing: 0) {
                change(L("7 天内新关注", "New, 7 days"), summary.arrivedRecently, symbol: "arrow.up.right", tint: .green)
                Divider().frame(height: 40)
                change(L("7 天内取关", "Left, 7 days"), summary.leftRecently, symbol: "arrow.down.right", tint: .red)
            }
            .padding(.vertical, 12)
            .background { CardSurface() }
            .overlay { selection(category == .changes) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(L("新关注：记录开始后出现在关注者列表第一页的人。取关：再次看到时 X 显示已不再关注你的人。",
                "New: people on the first page of your followers since recording began. Left: people X showed as no longer following you."))
    }

    private func change(_ title: String, _ value: Int, symbol: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: symbol).foregroundStyle(tint).font(.callout.weight(.semibold))
                Text(value, format: .number).font(.title2.weight(.semibold))
            }
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func fillHint(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text).font(.callout).foregroundStyle(.secondary)
            HStack {
                Button(L("打开关注者", "Followers")) { model.openOwnList("followers") }
                Button(L("打开正在关注", "Following")) { model.openOwnList("following") }
            }
            .buttonStyle(.glass)
        }
        .padding(14)
        .background { CardSurface() }
    }

    // MARK: List

    private func filters(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RelationCategory.allCases) { item in
                        let number = people.filter { item.includes($0, since: Self.changesSince) }.count
                        let label = "\(item.label)  \(number)"
                        if item == category {
                            Button(label) { choose(item) }.buttonStyle(.glassProminent)
                        } else {
                            Button(label) { choose(item) }.buttonStyle(.glass)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L("搜索名字、账号或简介", "Search names, handles or bios"), text: $search)
                        .textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: .capsule)
                .frame(maxWidth: 320)
                if let band {
                    Button {
                        withAnimation(.smooth(duration: 0.2)) { self.band = nil }
                    } label: {
                        Label(L("粉丝 ", "Followers ") + band.label, systemImage: "xmark")
                    }
                    .buttonStyle(.glass)
                    .help(L("取消粉丝量筛选", "Clear the follower-count filter"))
                }
                Text(L("\(count) 人", "\(count) people"))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Picker(L("排序", "Sort"), selection: $sort) {
                    ForEach(RelationSort.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(category == .changes)
                .help(category == .changes ? L("最近变化按时间排列", "Recent changes are in time order") : L("排序", "Sort"))
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // The list scrolls under the filters: they sit on the page's own colour.
            backdrop.mask(Rectangle().padding(.horizontal, -40))
        }
    }

    @ViewBuilder private func cards(_ list: [RelationPerson]) -> some View {
        if list.isEmpty {
            Text(people.isEmpty ? L("还没有记录", "Nothing recorded yet") : L("没有符合的人", "No one here"))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 460), spacing: 14)], spacing: 14) {
                ForEach(list) { person in
                    RelationCard(person: person, dark: dark,
                                 change: category == .changes ? Self.change(of: person, since: Self.changesSince) : nil) {
                        model.openProfile(person.handle)
                    }
                }
            }
        }
    }

    // MARK: Pieces

    private func selection(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: CardArt.radius, style: .continuous)
            .strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2)
    }

    private func percent(_ part: Int, _ whole: Int) -> String {
        whole > 0 ? (Double(part) / Double(whole)).formatted(.percent.precision(.fractionLength(0))) : "–"
    }

    /// As under the native cards (NativeFeedView).
    private var backdrop: some View { Self.backdrop(dark: dark) }

    /// The ground the app's own tabs share (relations, replies).
    static func backdrop(dark: Bool) -> some View {
        ZStack {
            (dark ? Color(red: 0.067, green: 0.071, blue: 0.082) : Color(red: 0.941, green: 0.945, blue: 0.957))
            LinearGradient(colors: [Color.blue.opacity(dark ? 0.07 : 0.05), .clear], startPoint: .top, endPoint: .center)
        }
        .ignoresSafeArea()
    }
}

/// A part of the overview: a title, an optional note beside it, and its content on a card's surface.
struct Panel<Content: View>: View {
    let title: String
    let note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            content
        }
        .padding(14)
        .background { CardSurface() }
    }
}

/// One ratio against its whole: the fill in the colour, the track a lighter step of it.
private struct Meter: View {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.2))
                Capsule().fill(color).frame(width: geometry.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: 6)
    }
}

/// A person in the relations tab: picture, name, check mark, handle, how they are tied to the account (its colour
/// as in the overview), bio, and how many follow them and they follow.
private struct RelationCard: View {
    let person: RelationPerson
    let dark: Bool
    let change: (left: Bool, at: Date)?
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                Avatar(url: person.avatar.isEmpty ? nil : person.avatar, size: 46)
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
                            Image(systemName: "lock.fill").foregroundStyle(.secondary).font(.caption2)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .opacity(hovering ? 1 : 0)
                    }
                    Text("@" + person.handle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    tie
                    if !person.bio.isEmpty {
                        Text(person.bio)
                            .font(.callout)
                            .lineLimit(2)
                            .foregroundStyle(.primary.opacity(0.85))
                            .padding(.top, 2)
                    }
                    Spacer(minLength: 0)
                    counts
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { CardSurface() }
            .overlay {
                RoundedRectangle(cornerRadius: CardArt.radius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(hovering ? 0.18 : 0), lineWidth: 1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovering = inside } }
        .help(L("打开 @\(person.handle) 的主页", "Open @\(person.handle)'s profile"))
        .contextMenu {
            Button(L("打开主页", "Open profile"), action: open)
            Button(L("复制账号", "Copy handle")) { copy("@" + person.handle) }
            Button(L("复制主页链接", "Copy profile link")) { copy("https://x.com/" + person.handle) }
        }
    }

    /// The tie as a coloured swatch and words in the text colour; a recent change says when.
    @ViewBuilder private var tie: some View {
        if let change {
            HStack(spacing: 5) {
                Image(systemName: change.left ? "arrow.down.right" : "arrow.up.right")
                    .foregroundStyle(change.left ? Color.red : Color.green)
                Text((change.left ? L("已取关 · ", "Unfollowed · ") : L("新关注 · ", "Followed · "))
                     + change.at.formatted(.relative(presentation: .named)))
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        } else if let tie = RelationTie(person) {
            HStack(spacing: 5) {
                Circle().fill(tie.color(dark: dark)).frame(width: 8, height: 8)
                Text(tie.cardLabel).foregroundStyle(.secondary)
            }
            .font(.caption)
        }
    }

    private var counts: some View {
        HStack(spacing: 10) {
            if let followers = person.followers {
                Text(L("粉丝 ", "") + followers.formatted(.number.notation(.compactName)) + L("", " followers"))
            }
            if let following = person.following {
                Text(L("关注 ", "") + following.formatted(.number.notation(.compactName)) + L("", " following"))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .padding(.top, 2)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
