import AVKit
import ImageIO
import SwiftUI

// MARK: Data sent by the page script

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

// MARK: Feed

/// The timeline as native cards in Liquid Glass, laid out in columns of at least 380pt like the web cards.
struct NativeFeedView: View {
    @ObservedObject var model: ReaderModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var position = ScrollPosition(edge: .top)
    @State private var layout = ColumnLayout()
    /// Where the scrolling last changed direction; the toolbar hides or comes back once it has moved far enough.
    @State private var scrollTurn: CGFloat = 0

    /// Column sizes for the window's width: one full-width column on a narrow window, more columns of
    /// 340–560pt as it widens, and on a very wide window the columns stop growing and sit in the middle.
    private struct Grid {
        let spacing: CGFloat
        let count: Int
        let columnWidth: CGFloat
        let contentWidth: CGFloat

        init(width: CGFloat) {
            spacing = width < 720 ? 10 : 14
            let minimum: CGFloat = 340
            let maximum: CGFloat = 560
            let available = max(0, width - spacing * 2)
            let fitting = max(1, Int((available + spacing) / (minimum + spacing)))
            count = min(fitting, 6)
            let even = (available - spacing * CGFloat(count - 1)) / CGFloat(count)
            columnWidth = count == 1 ? min(available, 680) : min(even, maximum)
            contentWidth = columnWidth * CGFloat(count) + spacing * CGFloat(count - 1)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let grid = Grid(width: geometry.size.width)
            let spacing = grid.spacing
            let loadingFirstScreen = model.feed.posts.isEmpty && (!model.feed.status.isEmpty || model.startingUp)
            ScrollView {
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: spacing) {
                        if loadingFirstScreen {
                            // Placeholder cards fill the first screen while X's first page loads.
                            ForEach(0..<grid.count, id: \.self) { column in
                                VStack(spacing: spacing) {
                                    ForEach(0..<4, id: \.self) { row in
                                        SkeletonCard(seed: column * 4 + row)
                                    }
                                }
                                .frame(width: grid.columnWidth)
                            }
                        } else {
                            ForEach(Array(columns(count: grid.count, width: grid.columnWidth).enumerated()),
                                    id: \.offset) { _, cards in
                                LazyVStack(spacing: spacing) {
                                    ForEach(cards) { card in
                                        FeedCardView(card: card, model: model)
                                    }
                                }
                                .frame(width: grid.columnWidth)
                            }
                        }
                    }
                    .frame(width: grid.contentWidth)
                    .frame(maxWidth: .infinity)
                    .animation(.smooth(duration: 0.25), value: grid.count)
                    if !model.feed.status.isEmpty, !loadingFirstScreen {
                        Text(model.feed.status)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 8)
                    }
                }
                .padding(spacing)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                // The page keeps about a screen and a half of cards ready below. The content height is watched too,
                // so the end being still in view after new cards arrived asks for more again.
                let near = geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height
                    <= geometry.containerSize.height * 1.5
                return [near ? 1 : 0, (geometry.contentSize.height / 200).rounded()]
            } action: { _, value in
                model.nativeScrolled(nearBottom: value[0] == 1)
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { old, new in
                toolbarFollowsScroll(from: old, to: new)
            }
            .onChange(of: model.feed.timeline) {
                model.setToolbarHidden(false)
                position.scrollTo(edge: .top)
            }
        }
        .background(backdrop)
    }

    /// Scrolling down hides the toolbar to give the cards the whole window; scrolling back up (or reaching the top)
    /// brings it back. Small movements either way are ignored, so it does not flicker.
    private func toolbarFollowsScroll(from old: CGFloat, to new: CGFloat) {
        if new < 24 {
            scrollTurn = new
            model.setToolbarHidden(false)
            return
        }
        let delta = new - old
        if delta == 0 { return }
        if Date().timeIntervalSince(model.toolbarChanged) < 0.5 {
            scrollTurn = new
            return
        }
        // A change of direction starts a new run.
        if (delta > 0) != (old > scrollTurn) { scrollTurn = old }
        if new - scrollTurn > 48 {
            model.setToolbarHidden(true)
        } else if scrollTurn - new > 48 {
            model.setToolbarHidden(false)
        }
    }

    /// Each card keeps the column it was first given (so a card, and a video playing in it, is never rebuilt
    /// because others arrived); a new card goes to the column that is shortest so far, by an estimate of heights.
    private func columns(count: Int, width: CGFloat) -> [[FeedCard]] {
        layout.reset(count: count, timeline: model.feed.timeline)
        var columns = Array(repeating: [FeedCard](), count: count)
        var heights = Array(repeating: CGFloat(0), count: count)
        for card in model.feed.posts {
            let index = layout.column[card.id] ?? (heights.indices.min { heights[$0] < heights[$1] } ?? 0)
            layout.column[card.id] = index
            columns[index].append(card)
            heights[index] += estimatedHeight(card, width: width) + 14
        }
        return columns
    }

    private func estimatedHeight(_ card: FeedCard, width: CGFloat) -> CGFloat {
        let textWidth = max(120, width - 82)
        return card.members.reduce(28) { total, post in
            var height: CGFloat = 84
            let lines = post.text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { lines, line in
                lines + max(1, Int(ceil(CGFloat(line.count) * 15 / textWidth)))
            }
            height += CGFloat(lines) * 21
            if let photo = post.photos.first { height += textWidth / max(0.5, min(2.5, photo.aspect)) + 8 }
            if let video = post.video { height += textWidth / max(0.5, min(2.5, video.aspect)) + 8 }
            if let link = post.link { height += (link.image == nil ? 0 : textWidth / max(1, link.aspect)) + 60 }
            if post.quote != nil { height += 110 }
            return total + height
        }
    }

    /// A soft tint behind the glass, so it has something to pick up.
    private var backdrop: some View {
        let dark = colorScheme == .dark
        return ZStack {
            (dark ? Color(red: 0.04, green: 0.06, blue: 0.08) : Color(red: 0.93, green: 0.95, blue: 0.97))
            RadialGradient(colors: [Color.blue.opacity(dark ? 0.28 : 0.22), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 700)
            RadialGradient(colors: [Color.pink.opacity(dark ? 0.16 : 0.16), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 600)
            RadialGradient(colors: [Color.teal.opacity(dark ? 0.16 : 0.16), .clear],
                           center: .bottom, startRadius: 0, endRadius: 700)
        }
        .ignoresSafeArea()
    }
}

/// Remembers the column of each card until the number of columns or the timeline changes.
final class ColumnLayout {
    var column: [String: Int] = [:]
    private var count = 0
    private var timeline = ""

    func reset(count: Int, timeline: String) {
        guard count != self.count || timeline != self.timeline else { return }
        self.count = count
        self.timeline = timeline
        column = [:]
    }
}

// MARK: Card

struct FeedCardView: View {
    let card: FeedCard
    let model: ReaderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(card.members.enumerated()), id: \.element.id) { index, post in
                FeedPostView(post: post, model: model, continues: index < card.members.count - 1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

struct FeedPostView: View {
    let post: FeedPost
    let model: ReaderModel
    /// Another post of the thread follows in the same card.
    let continues: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 4) {
                Avatar(url: post.avatar, size: 40)
                if continues {
                    Capsule()
                        .fill(.secondary.opacity(0.35))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 40)

            VStack(alignment: .leading, spacing: 6) {
                if let social = post.social {
                    Label(social, systemImage: "arrow.2.squarepath")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline) {
                    if let author = post.author { AuthorLine(author: author) }
                    Spacer(minLength: 4)
                    ActionButton(post: post, model: model, action: "more", symbol: "ellipsis", label: "更多")
                }
                if !post.text.isEmpty {
                    Text(post.attributedText)
                        .font(.system(size: 15))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note = post.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .cardControl { model.cardAction(post.path, "translation") }
                }
                if post.showMore {
                    Text("显示更多").font(.callout).foregroundStyle(.tint)
                }
                PhotoGrid(photos: post.photos)
                if let video = post.video {
                    InlineVideo(media: video) { model.openPost(post.path) }
                }
                if let link = post.link { LinkPreview(link: link) }
                if let quote = post.quote { QuoteView(quote: quote) }
                ActionBar(post: post, model: model)
            }
            .padding(.bottom, continues ? 14 : 0)
        }
        .contentShape(.rect)
        .onTapGesture { model.openPost(post.path) }
        .environment(\.openURL, OpenURLAction { url in
            model.open(url)
            return .handled
        })
    }
}

struct AuthorLine: View {
    let author: FeedPost.Author

    var body: some View {
        HStack(spacing: 4) {
            Text(author.name).fontWeight(.semibold).lineLimit(1)
            if author.verified {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.blue).font(.caption)
            }
            Text([author.handle, author.time].filter { !$0.isEmpty }.joined(separator: " · "))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.system(size: 14))
    }
}

struct Avatar: View {
    let url: String?
    let size: CGFloat

    var body: some View {
        CachedImage(url: url.flatMap(URL.init(string:))) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Circle().fill(.quaternary)
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }
}

struct MediaImage: View {
    let media: FeedPost.Media
    var maxAspect = 2.5

    var body: some View {
        Color.clear
            .aspectRatio(max(0.6, min(maxAspect, media.aspect)), contentMode: .fit)
            .overlay {
                CachedImage(url: URL(string: media.url)) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
            }
            .clipShape(.rect(cornerRadius: 10))
    }
}

struct PhotoGrid: View {
    let photos: [FeedPost.Media]

    var body: some View {
        switch photos.count {
        case 0:
            EmptyView()
        case 1:
            MediaImage(media: photos[0])
        default:
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                ForEach(Array(photos.prefix(4).enumerated()), id: \.offset) { _, photo in
                    Color.clear
                        .aspectRatio(photos.count == 2 ? 0.8 : 1.3, contentMode: .fit)
                        .overlay {
                            CachedImage(url: URL(string: photo.url)) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Rectangle().fill(.quaternary)
                            }
                        }
                        .clipped()
                }
            }
            .clipShape(.rect(cornerRadius: 10))
        }
    }
}

struct LinkPreview: View {
    let link: FeedPost.Link

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let image = link.image {
                MediaImage(media: .init(url: image, aspect: link.aspect))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10))
            }
            Text(link.title)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .padding(10)
        }
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .clipShape(.rect(cornerRadius: 10))
    }
}

struct QuoteView: View {
    let quote: FeedPost.Quote

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Avatar(url: quote.avatar, size: 20)
                if let author = quote.author { AuthorLine(author: author) }
            }
            if !quote.text.isEmpty {
                Text(quote.text)
                    .font(.system(size: 14))
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let photo = quote.photo { MediaImage(media: photo, maxAspect: 2) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }
}

struct ActionBar: View {
    let post: FeedPost
    let model: ReaderModel

    var body: some View {
        HStack(spacing: 0) {
            button("reply", "bubble.left", "回复")
            Spacer(minLength: 4)
            button("repost", "arrow.2.squarepath", "转帖", activeColor: .green)
            Spacer(minLength: 4)
            button("like", "heart", "喜欢", activeSymbol: "heart.fill", activeColor: .pink)
            Spacer(minLength: 4)
            button("analytics", "chart.bar", "查看")
            Spacer(minLength: 4)
            button("bookmark", "bookmark", "书签", activeSymbol: "bookmark.fill", activeColor: .blue)
            button("share", "square.and.arrow.up", "分享")
                .padding(.leading, 10)
        }
        .padding(.top, 2)
    }

    private func button(_ action: String, _ symbol: String, _ label: String,
                        activeSymbol: String? = nil, activeColor: Color = .accentColor) -> ActionButton {
        ActionButton(post: post, model: model, action: action, symbol: symbol, label: label,
                     activeSymbol: activeSymbol, activeColor: activeColor)
    }
}

/// One of a card's buttons. It runs X's own button for the post, and passes its frame along so that X's menu
/// can open next to it.
struct ActionButton: View {
    let post: FeedPost
    let model: ReaderModel
    let action: String
    let symbol: String
    let label: String
    var activeSymbol: String?
    var activeColor: Color = .accentColor
    @State private var frame: CGRect?

    var body: some View {
        let state = post.actions[action]
        let active = state?.active ?? false
        HStack(spacing: 4) {
            Image(systemName: active ? (activeSymbol ?? symbol) : symbol)
            if let count = state?.count, !count.isEmpty { Text(count).monospacedDigit() }
        }
        .font(.system(size: 13))
        .foregroundStyle(active ? activeColor : .secondary)
        .padding(.vertical, 3)
        .padding(.horizontal, 2)
        .cardControl { model.cardAction(post.path, action, frame: frame) }
        .accessibilityLabel(label)
        .help(label)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("detail")) } action: { frame = $0 }
    }
}

// MARK: Video

/// A post's video in the card. Videos start on a click with the system player's controls; animated GIFs play
/// muted on a loop while they are on screen. Without a file (X's response not seen yet) the post opens instead.
struct InlineVideo: View {
    let media: FeedPost.Media
    let openPost: () -> Void
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?

    private var isGIF: Bool { media.gif ?? false }
    private var file: URL? { media.src.flatMap(URL.init(string:)) }

    var body: some View {
        MediaImage(media: media)
            .overlay {
                if let player {
                    PlayerView(player: player, controls: !isGIF)
                        .clipShape(.rect(cornerRadius: 10))
                } else if !isGIF {
                    Image(systemName: "play.fill")
                        .font(.title2)
                        .padding(16)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
            }
            // A click on the video plays or pauses it instead of opening the post like the rest of the card. While
            // it plays, the player view itself toggles (so its own controls keep their clicks); this only keeps
            // that click from reaching the card.
            .cardControl { if player == nil, !isGIF { start() } }
            .help(isGIF ? "" : player == nil ? (file == nil ? "打开帖子播放" : "播放") : "点按暂停或继续播放")
            // The player's own full-screen button does nothing inside the SwiftUI card, so this one opens the
            // video in a full-screen window of its own.
            .overlay(alignment: .topTrailing) {
                if let player, !isGIF {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .padding(8)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .padding(8)
                        .cardControl { VideoFullScreen.shared.present(player) }
                        .help("全屏播放")
                }
            }
            .overlay(alignment: .bottomLeading) {
                if isGIF {
                    Text("GIF")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .glassEffect(.regular, in: .capsule)
                        .padding(8)
                }
            }
            .onAppear { if isGIF { start() } }
            .onDisappear(perform: stop)
            .onChange(of: media.src) { if isGIF, player == nil { start() } }
    }

    private func start() {
        #if DEBUG_PROBE
        print("VIDEO-START", media.src ?? "nil", "gif", isGIF)
        fflush(stdout)
        #endif
        guard let file else {
            if !isGIF { openPost() }
            return
        }
        let queue = AVQueuePlayer()
        if isGIF {
            queue.isMuted = true
            looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: file))
        } else {
            queue.insert(AVPlayerItem(url: file), after: nil)
        }
        player = queue
        queue.play()
        #if DEBUG_PROBE
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(500))
                let item = queue.currentItem
                print("VIDEO-STATE", item?.status.rawValue ?? -1, item?.error.map { "\($0)" } ?? "-",
                      String(format: "%.1f", queue.currentTime().seconds), "rate", queue.rate)
                fflush(stdout)
            }
        }
        #endif
    }

    private func stop() {
        player?.pause()
        looper = nil
        player = nil
    }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    let controls: Bool

    /// Plays or pauses on a click on the picture; clicks on the floating controls go to the controls as before.
    final class ClickToggleView: AVPlayerView {
        var toggles = true

        override func mouseDown(with event: NSEvent) {
            guard toggles, let player else { return super.mouseDown(with: event) }
            if event.clickCount > 1 { return super.mouseDown(with: event) }
            if player.rate == 0 {
                if let item = player.currentItem, item.currentTime() >= item.duration { player.seek(to: .zero) }
                player.play()
            } else {
                player.pause()
            }
        }
    }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = ClickToggleView()
        view.toggles = controls
        view.player = player
        // A slim bar along the bottom edge: the floating panel covers most of a video this small.
        view.controlsStyle = controls ? .inline : .none
        view.videoGravity = .resizeAspect
        view.allowsPictureInPicturePlayback = controls
        view.showsFullScreenToggleButton = false
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

extension View {
    /// A control inside a card. The card opens its post on a click, and that tap gesture would otherwise also
    /// take clicks meant for buttons inside it, so these take theirs with a higher priority.
    func cardControl(enabled: Bool = true, action: @escaping () -> Void) -> some View {
        contentShape(.rect)
            .highPriorityGesture(TapGesture().onEnded(action), including: enabled ? .all : .subviews)
            .accessibilityAddTraits(.isButton)
    }
}

/// Plays a card's video full screen in a window of its own, sharing the card's player so playback carries on where
/// it was. Leaving full screen (Esc or the green button) closes the window and the video keeps playing in the card.
@MainActor
final class VideoFullScreen: NSObject, NSWindowDelegate {
    static let shared = VideoFullScreen()
    private var window: NSWindow?

    func present(_ player: AVPlayer) {
        guard window == nil else { return }
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = false
        view.allowsPictureInPicturePlayback = true
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let window = NSWindow(contentRect: screen?.frame ?? NSRect(x: 0, y: 0, width: 1280, height: 720),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = view
        window.delegate = self
        self.window = window
        window.makeKeyAndOrderFront(nil)
        window.toggleFullScreen(nil)
        if player.rate == 0 { player.play() }
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        (window?.contentView as? AVPlayerView)?.player = nil
        window?.delegate = nil
        window = nil
    }
}

// MARK: First screen

/// A card-shaped placeholder shown while the first posts load, with a soft pulse.
struct SkeletonCard: View {
    let seed: Int
    @State private var dim = false

    var body: some View {
        let lines = [3, 2, 4, 2, 3, 1][seed % 6]
        let media = seed % 3 != 1
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(.quaternary).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 140, height: 12)
                ForEach(0..<lines, id: \.self) { line in
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                        .frame(height: 12)
                        .frame(maxWidth: line == lines - 1 ? 180 : .infinity, alignment: .leading)
                }
                if media {
                    RoundedRectangle(cornerRadius: 10).fill(.quaternary)
                        .aspectRatio(seed % 2 == 0 ? 1.6 : 1.2, contentMode: .fit)
                        .padding(.top, 4)
                }
                RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(height: 10).padding(.top, 4)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .opacity(dim ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true).delay(Double(seed % 3) * 0.15),
                   value: dim)
        .onAppear { dim = true }
        .accessibilityLabel("正在加载")
    }
}

// MARK: Images

/// Loads an image only when its card is on screen (the columns are lazy), decodes it off the main thread at the
/// size it is shown, and keeps it in memory so scrolling back does not fetch or decode it again.
struct CachedImage<Content: View, Placeholder: View>: View {
    let url: URL?
    let content: (Image) -> Content
    let placeholder: () -> Placeholder
    @State private var image: NSImage?

    init(url: URL?, @ViewBuilder content: @escaping (Image) -> Content,
         @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.content = content
        self.placeholder = placeholder
        _image = State(initialValue: url.flatMap { ImagePipeline.shared.cached($0) })
    }

    var body: some View {
        Group {
            if let image {
                content(Image(nsImage: image))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let cached = ImagePipeline.shared.cached(url) { image = cached; return }
            let loaded = await ImagePipeline.shared.image(for: url)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.15)) { image = loaded }
        }
    }
}

@MainActor
final class ImagePipeline {
    static let shared = ImagePipeline()
    /// Wide enough for a 560pt column on a Retina screen.
    nonisolated private static let maxPixel: CGFloat = 1200
    private let cache = NSCache<NSURL, NSImage>()
    private var loading: [URL: Task<NSImage?, Never>] = [:]

    private init() {
        cache.totalCostLimit = 256 * 1024 * 1024
    }

    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    func image(for url: URL) async -> NSImage? {
        if let image = cached(url) { return image }
        // Two cards showing the same picture (an avatar) share one download.
        let task = loading[url] ?? Task.detached(priority: .userInitiated) {
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
            return Self.decode(data)
        }
        loading[url] = task
        let image = await task.value
        loading[url] = nil
        if let image {
            let pixels = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh } ?? 0
            cache.setObject(image, forKey: url as NSURL, cost: pixels * 4)
        }
        return image
    }

    nonisolated private static func decode(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}
