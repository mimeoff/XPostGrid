import AppKit
import WebKit

/// The file picker X's pages ask for (a picture for an article's cover or body, a photo or video for a post or
/// reply). WebKit leaves it to the app: without one, X's buttons for adding media do nothing. It opens as a sheet
/// on the page's window, or on its own for a page out of sight.
@MainActor
enum FilePicker {
    static func choose(_ parameters: WKOpenPanelParameters, for webView: WKWebView,
                       completion: @escaping @MainActor @Sendable ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.prompt = L("选择", "Choose")
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            completion(response == .OK ? panel.urls : nil)
        }
        if let window = webView.window {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }
}
