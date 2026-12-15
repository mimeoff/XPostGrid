import SwiftUI

/// The replies tab of the account's own profile, on one screen at any size: whom it replied to, as a bagua (see
/// ReplyBagua), and beside it (under it, in a narrow window) the numbers: the most answered, how the replies divide
/// by tie, and how they were received. From the replies recorded on this Mac (see ReplyLog).
struct ReplyAnalysisView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var log: ReplyLog
    @Environment(\.colorScheme) private var colorScheme
    @State private var period: Period = .all
    /// The days the custom period runs from and to, both whole.
    @State private var customFrom = Date()
    @State private var customTo = Date()

    enum Period: String, CaseIterable, Identifiable {
        case all, today, week, month, custom
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: L("全部", "All")
            case .today: L("今天", "Today")
            case .week: L("7 天", "7 days")
            case .month: L("30 天", "30 days")
            case .custom: L("自定义", "Custom")
            }
        }
    }

    /// The times the period runs between (seconds since 1970, the end not included); nil for all of them.
    private var bounds: (from: Double, to: Double)? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let days: (Date, Date)
        switch period {
        case .all: return nil
        case .today: days = (today, tomorrow)
        case .week: days = (calendar.date(byAdding: .day, value: -6, to: today)!, tomorrow)
        case .month: days = (calendar.date(byAdding: .day, value: -29, to: today)!, tomorrow)
        case .custom:
            let first = calendar.startOfDay(for: min(customFrom, customTo))
            let last = calendar.startOfDay(for: max(customFrom, customTo))
            days = (first, calendar.date(byAdding: .day, value: 1, to: last)!)
        }
        return (days.0.timeIntervalSince1970, days.1.timeIntervalSince1970)
    }

    /// One person answered: how often, and how those replies were received.
    struct Row: Identifiable {
        let id: String
        let name: String
        let avatar: String?
        var count = 0
        var likes = 0
        var views = 0
        var tie: RelationTie?
    }

    /// What the replies in the period add up to.
    struct Totals {
        var replies = 0
        var received = 0
        var reposts = 0
        var likes = 0
        var views = 0
        var first: Double = 0
        var last: Double = 0
        /// Replies by the tie to the person answered; nil for none (people the account and they don't follow).
        var byTie: [RelationTie?: Int] = [:]
    }

    private var dark: Bool { colorScheme == .dark }

    var body: some View {
        let (rows, totals) = summary()
        GeometryReader { geometry in
            let size = geometry.size
            // The numbers beside the chart where the window is wide enough for both, else under it.
            if size.width >= 1000 {
                let side = min(max(size.width * 0.26, 300), 400)
                HStack(spacing: 0) {
                    chart(rows, totals)
                        .frame(width: size.width - side - 1, height: size.height)
                    Divider()
                    ScrollView { self.side(rows, totals, columns: 1).padding(18) }
                        .scrollIndicators(.never)
                        .frame(width: side)
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        chart(rows, totals)
                            .frame(height: min(max(size.width, 420), max(size.height, 420)))
                        self.side(rows, totals, columns: size.width >= 680 ? 2 : 1)
                            .padding(18)
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .background(RelationsView.backdrop(dark: dark))
        .onAppear { model.refreshWorkbenchTies() }
    }

    private func chart(_ rows: [Row], _ totals: Totals) -> some View {
        ZStack(alignment: .topLeading) {
            if rows.isEmpty {
                empty
            } else {
                ReplyBagua(rows: rows, totals: totals, often: Self.often(rows, totals), dark: dark) { model.openProfile($0) }
                    .padding(.top, 12)
            }
        }
    }

    /// From how many replies someone counts as answered often: more than the average, and at least twice.
    static func often(_ rows: [Row], _ totals: Totals) -> Int {
        guard !rows.isEmpty else { return 2 }
        return max(2, Int((Double(totals.replies) / Double(rows.count)).rounded(.up)))
    }

    private func summary() -> ([Row], Totals) {
        guard let own = model.ownHandle?.lowercased() else { return ([], Totals()) }
        let bounds = bounds
        var rows: [String: Row] = [:]
        var totals = Totals()
        for reply in log.replies.values where reply.owner == own
            && bounds.map({ reply.at >= $0.from && reply.at < $0.to }) ?? true {
            var row = rows[reply.to] ?? Row(id: reply.to, name: log.people[reply.to]?.name ?? reply.to,
                                            avatar: log.people[reply.to]?.avatar, tie: tie(of: reply.to))
            row.count += 1
            row.likes += reply.likes
            row.views += reply.views
            rows[reply.to] = row
            totals.replies += 1
            totals.received += reply.replies
            totals.reposts += reply.reposts
            totals.likes += reply.likes
            totals.views += reply.views
            if reply.at > 0 {
                totals.first = totals.first == 0 ? reply.at : min(totals.first, reply.at)
                totals.last = max(totals.last, reply.at)
            }
            totals.byTie[row.tie, default: 0] += 1
        }
        let sorted = rows.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.likes > $1.likes }
        return (sorted, totals)
    }

    private func tie(of handle: String) -> RelationTie? {
        switch model.workbench.relation(ofHandle: handle) {
        case .mutual: .mutual
        case .follower: .fan
        case .following: .notBack
        case .stranger, .unknown, .own: nil
        }
    }

    // MARK: Filtering by date

    /// The filter at the top of the side: the periods, the custom one's days, and the last thirty days' replies a
    /// bar each, the days in the period lit; a bar clicked shows that day alone.
    private func filter(_ totals: Totals) -> some View {
        Panel(title: L("筛选", "Filter"), note: period == .all ? nil : L("\(totals.replies) 条", "\(totals.replies)")) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("", selection: $period.animation(.smooth(duration: 0.2))) {
                    ForEach(Period.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if period == .custom {
                    HStack(spacing: 8) {
                        DatePicker("", selection: $customFrom, in: ...Date(), displayedComponents: .date)
                            .labelsHidden()
                        Text("–").foregroundStyle(.secondary)
                        DatePicker("", selection: $customTo, in: ...Date(), displayedComponents: .date)
                            .labelsHidden()
                    }
                    .datePickerStyle(.compact)
                }
                days
            }
        }
    }

    /// The last thirty days, a bar each as tall as its replies.
    private var days: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let own = model.ownHandle?.lowercased() ?? ""
        var counts = [Int](repeating: 0, count: 30)
        let start = calendar.date(byAdding: .day, value: -29, to: today)!.timeIntervalSince1970
        for reply in log.replies.values where reply.owner == own && reply.at >= start {
            let day = Int((reply.at - start) / 86400)
            if counts.indices.contains(day) { counts[day] += 1 }
        }
        let most = max(1, counts.max() ?? 1)
        let bounds = bounds
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<30, id: \.self) { index in
                    let date = calendar.date(byAdding: .day, value: index, to: Date(timeIntervalSince1970: start))!
                    let lit = bounds.map { date.timeIntervalSince1970 >= $0.from && date.timeIntervalSince1970 < $0.to } ?? true
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(lit ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(height: counts[index] == 0 ? 2 : max(4, 44 * CGFloat(counts[index]) / CGFloat(most)))
                        .frame(maxWidth: .infinity, maxHeight: 44, alignment: .bottom)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.smooth(duration: 0.2)) {
                                customFrom = date
                                customTo = date
                                period = .custom
                            }
                        }
                        .help(date.formatted(date: .abbreviated, time: .omitted) + " · " + L("\(counts[index]) 条回复", "\(counts[index]) replies"))
                }
            }
            HStack {
                Text(Date(timeIntervalSince1970: start).formatted(.dateTime.month().day()))
                Spacer()
                Text(L("今天", "Today"))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(period == .all ? L("还没有记录到回复", "No replies recorded yet")
                                : L("这段时间里没有记录到回复", "No replies recorded in this time"))
                .font(.title3.weight(.semibold))
            Text(L("打开你的“回复”标签往下滚动，看到的回复会记在这台 Mac 上；打开帖子时看到的你的回复也会记下。",
                   "Scroll your Replies tab and the replies seen are recorded on this Mac, as are yours in posts you open."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button(L("打开回复列表", "Open your replies")) { model.openOwnList("with_replies") }
                .buttonStyle(.glass)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Beside the chart

    private func side(_ rows: [Row], _ totals: Totals, columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: columns),
                      alignment: .leading, spacing: 14) {
                filter(totals)
                Panel(title: L("概览", "Overview"), note: range(totals)) {
                    HStack(spacing: 0) {
                        figure("\(totals.replies)", L("条回复", "replies"))
                        figure("\(rows.count)", L("位用户", "people"))
                        figure(rows.isEmpty ? "0" : String(format: "%.1f", Double(totals.replies) / Double(rows.count)),
                               L("条 / 人", "per person"))
                    }
                }
                Panel(title: L("回复给谁", "Replied to"), note: nil) { ties(totals) }
                Panel(title: L("回复最多", "Most answered"), note: nil) { ranking(rows) }
                Panel(title: L("收到的互动", "How they did"), note: nil) { received(totals) }
            }
            Button(L("打开回复列表", "Open your replies")) { model.openOwnList("with_replies") }
                .font(.callout)
                .buttonStyle(.link)
        }
    }

    private func range(_ totals: Totals) -> String? {
        guard totals.first > 0 else { return nil }
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        let first = Date(timeIntervalSince1970: totals.first).formatted(style)
        let last = Date(timeIntervalSince1970: totals.last).formatted(style)
        return first == last ? first : "\(first) – \(last)"
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The replies divided by the tie to the person answered: a bar, and its legend with each share.
    private func ties(_ totals: Totals) -> some View {
        let parts: [(String, Color, Int)] = RelationTie.allCases.map { ($0.label, $0.color(dark: dark), totals.byTie[$0] ?? 0) }
            + [(L("未关注", "Not following"), Color.gray.opacity(0.6), totals.byTie[nil] ?? 0)]
        let whole = max(1, totals.replies)
        return VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        if part.2 > 0 {
                            Rectangle().fill(part.1)
                                .frame(width: max(2, (geometry.size.width - 6) * CGFloat(part.2) / CGFloat(whole)))
                        }
                    }
                }
            }
            .frame(height: 10)
            .clipShape(Capsule())
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                HStack(spacing: 8) {
                    Circle().fill(part.1).frame(width: 8, height: 8)
                    Text(part.0).font(.callout)
                    Spacer()
                    Text("\(part.2)").font(.callout.weight(.semibold)).monospacedDigit()
                    Text("\(Int((Double(part.2) / Double(whole) * 100).rounded()))%")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                }
            }
        }
    }

    private func ranking(_ rows: [Row]) -> some View {
        let most = max(1, rows.first?.count ?? 1)
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rows.prefix(10).enumerated()), id: \.element.id) { index, row in
                Button { model.openProfile(row.id) } label: {
                    HStack(spacing: 8) {
                        Text("\(index + 1)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .monospacedDigit().frame(width: 16, alignment: .trailing)
                        Avatar(url: row.avatar, size: 26)
                            .overlay(Circle().strokeBorder(row.tie?.color(dark: dark) ?? .gray.opacity(0.5), lineWidth: 2))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.name).font(.callout).lineLimit(1)
                            GeometryReader { geometry in
                                Capsule().fill((row.tie?.color(dark: dark) ?? .gray).opacity(0.7))
                                    .frame(width: max(4, geometry.size.width * CGFloat(row.count) / CGFloat(most)))
                            }
                            .frame(height: 4)
                        }
                        Text("\(row.count)").font(.callout.weight(.semibold)).monospacedDigit()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("@\(row.id) · " + L("回复 \(row.count) 次，收到 \(row.likes) 个赞", "\(row.count) replies, \(row.likes) likes"))
            }
        }
    }

    private func received(_ totals: Totals) -> some View {
        let average = totals.replies > 0 ? Double(totals.views) / Double(totals.replies) : 0
        return VStack(spacing: 10) {
            HStack(spacing: 0) {
                stat("heart.fill", .pink, Double(totals.likes), L("点赞", "Likes"))
                stat("bubble.left.fill", .blue, Double(totals.received), L("回复", "Replies"))
                stat("arrow.2.squarepath", .green, Double(totals.reposts), L("转帖", "Reposts"))
            }
            HStack(spacing: 0) {
                stat("chart.bar.fill", .secondary, Double(totals.views), L("浏览", "Views"))
                stat("divide", .secondary, average, L("平均浏览", "Avg. views"))
                Spacer().frame(maxWidth: .infinity)
            }
        }
    }

    private func stat(_ symbol: String, _ color: some ShapeStyle, _ value: Double, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: symbol).imageScale(.small).foregroundStyle(color)
                Text(ReplyStats.short(value)).font(.headline).monospacedDigit()
            }
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

