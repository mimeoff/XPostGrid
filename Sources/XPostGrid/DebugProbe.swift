#if DEBUG_PROBE
import Foundation
import WebKit

/// Debug builds only (./build.sh --debug-probe): runs JavaScript dropped into $XPOSTGRID_PROBE_DIR/in.js
/// in the feed and writes the result to out.txt, so the page can be inspected from a terminal.
@MainActor
enum DebugProbe {
    private static var timer: Timer?

    static func start(feed: WKWebView) {
        guard let directory = ProcessInfo.processInfo.environment["XPOSTGRID_PROBE_DIR"] else { return }
        let input = URL(fileURLWithPath: directory).appendingPathComponent("in.js")
        let output = URL(fileURLWithPath: directory).appendingPathComponent("out.txt")
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let script = try? String(contentsOf: input, encoding: .utf8) else { return }
                try? FileManager.default.removeItem(at: input)
                let world = script.hasPrefix("//page") ? WKContentWorld.page : readerWorld
                feed.callAsyncJavaScript(script, arguments: [:], in: nil, in: world) { result in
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
#endif
