import AVKit
import SwiftUI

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
            .help(isGIF ? "" : player == nil ? (file == nil ? L("打开帖子播放", "Open the post to play") : L("播放", "Play"))
                  : L("点按暂停或继续播放", "Click to pause or resume"))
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
                        .help(L("全屏播放", "Play full screen"))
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
