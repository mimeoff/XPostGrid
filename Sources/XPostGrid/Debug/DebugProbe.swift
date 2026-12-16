#if DEBUG_PROBE
import AppKit
import QuartzCore
import WebKit

/// Debug builds only (./build.sh --debug-probe): runs JavaScript dropped into $XPOSTGRID_PROBE_DIR/in.js
/// in the feed and writes the result to out.txt, so the page can be inspected from a terminal.
@MainActor
enum DebugProbe {
    private static var timer: Timer?

    private static var frames: FrameMonitor?
    /// The reply page, for scripts that start with //reply (run in its page world).
    static var replyPage: (() -> WKWebView?)?
    /// The post page, for scripts that start with //post.
    static var postPage: (() -> WKWebView?)?
    /// For "//notices N" (or "//notices N replies", replies and mentions only): pops up X's newest N
    /// notifications, as if they had just come.
    static var showNotices: ((Int, Bool) -> Void)?
    /// For "//open /name/status/id": opens the post as a click on its card does; "//close" closes the sheet.
    static var openPost: ((String?) -> Void)?
    /// For "//replyto /name/status/id": a card's Reply on that post.
    static var replyTo: ((String) -> Void)?
    /// For "//tab native:replies": goes to the account's own profile and opens one of the app's tabs there.
    static var openTab: ((String) -> Void)?
    /// When the last "//open" was asked, for the post page's timings.
    static var opened = Date()

    static func time(_ step: String) {
        print(String(format: "POSTPAGE %5.0f ms  %@", Date().timeIntervalSince(opened) * 1000, step))
        fflush(stdout)
    }

    static func start(feed: WKWebView) {
        guard let directory = ProcessInfo.processInfo.environment["XPOSTGRID_PROBE_DIR"] else { return }
        // Counting frames keeps a display link running, which wakes the GPU by itself: only when asked for.
        if ProcessInfo.processInfo.environment["XPOSTGRID_FRAMES"] != nil { frames = FrameMonitor() }
        let input = URL(fileURLWithPath: directory).appendingPathComponent("in.js")
        let output = URL(fileURLWithPath: directory).appendingPathComponent("out.txt")
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let script = try? String(contentsOf: input, encoding: .utf8) else { return }
                try? FileManager.default.removeItem(at: input)
                if script.hasPrefix("//notices") {
                    let words = script.dropFirst(9).split(separator: " ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    showNotices?(words.first.flatMap { Int($0) } ?? 3, words.contains("replies"))
                    try? "ok".write(to: output, atomically: true, encoding: .utf8)
                    return
                }
                if script.hasPrefix("//tab") {
                    openTab?(script.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines))
                    try? "ok".write(to: output, atomically: true, encoding: .utf8)
                    return
                }
                if script.hasPrefix("//replyto") {
                    replyTo?(script.dropFirst(9).trimmingCharacters(in: .whitespacesAndNewlines))
                    try? "ok".write(to: output, atomically: true, encoding: .utf8)
                    return
                }
                if script.hasPrefix("//open") || script.hasPrefix("//close") {
                    let path = script.hasPrefix("//open") ? script.dropFirst(6).trimmingCharacters(in: .whitespacesAndNewlines) : nil
                    opened = Date()
                    openPost?(path)
                    try? "ok".write(to: output, atomically: true, encoding: .utf8)
                    return
                }
                let reply = script.hasPrefix("//reply"), post = script.hasPrefix("//post")
                let world = script.hasPrefix("//page") || reply || post ? WKContentWorld.page : readerWorld
                guard let target = reply ? replyPage?() : post ? postPage?() : feed else { return }
                target.callAsyncJavaScript(script, arguments: [:], in: nil, in: world) { result in
                    let text: String
                    switch result {
                    case .success(let value): text = "\(value)"
                    case .failure(let error): text = "ERROR \(error)"
                    }
                    try? text.write(to: output, atomically: true, encoding: .utf8)
                }
            }
        }
    }
}
/// Prints every two seconds how many frames the main screen showed and how many came late (over 25 ms apart).
@MainActor
final class FrameMonitor: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var count = 0
    private var late = 0
    private var worst: CFTimeInterval = 0
    private var window: CFTimeInterval = 0

    override init() {
        super.init()
        link = NSScreen.main?.displayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        if last > 0 {
            let gap = now - last
            count += 1
            if gap > 0.025 { late += 1 }
            worst = max(worst, gap)
        }
        last = now
        if window == 0 { window = now }
        if now - window >= 2 {
            print("FRAMES \(count) late \(late) worst \(Int(worst * 1000))ms")
            fflush(stdout)
            count = 0; late = 0; worst = 0; window = now
        }
    }
}
#endif
