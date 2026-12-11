import Foundation
import WebKit

/// The page scripts run in their own content world, like Electron's isolated preload.
let readerWorld = WKContentWorld.world(name: "XPostGrid")

let safariUserAgent =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

func isXURL(_ url: URL?) -> Bool {
    guard let url, url.scheme == "https", url.user == nil, url.password == nil else { return false }
    return url.host == "x.com" || url.host == "www.x.com"
}

func resourceText(_ name: String, _ ext: String) -> String {
    guard let url = Bundle.main.url(forResource: name, withExtension: ext),
          let text = try? String(contentsOf: url, encoding: .utf8) else {
        assertionFailure("Missing resource \(name).\(ext)")
        return ""
    }
    return text
}

func jsStringLiteral(_ text: String) -> String {
    let data = (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8)
    return String(data: data, encoding: .utf8) ?? "\"\""
}

/// Gives timeline-preload.js the ipcRenderer-shaped API it uses under Electron.
let bridgeScript = """
(() => {
    const listeners = new Map();
    globalThis.readerBridge = {
        send(channel, ...args) {
            window.webkit.messageHandlers.reader.postMessage({ channel, args });
        },
        invoke(channel, ...args) {
            return window.webkit.messageHandlers.readerInvoke.postMessage({ channel, args });
        },
        on(channel, listener) {
            if (!listeners.has(channel)) listeners.set(channel, []);
            listeners.get(channel).push(listener);
        },
        __emit(channel, args) {
            for (const listener of listeners.get(channel) || []) listener({}, ...args);
        }
    };
})();
"""

/// Adds a stylesheet to X pages once the document exists.
func styleScript(_ css: String, id: String) -> String {
    """
    (() => {
        if (!['x.com', 'www.x.com'].includes(location.hostname) || document.getElementById('\(id)')) return;
        const style = document.createElement('style');
        style.id = '\(id)';
        style.textContent = \(jsStringLiteral(css));
        (document.head || document.documentElement).append(style);
    })();
    """
}

enum TranslationError: Error {
    case http(Int)
    case unexpected
}

/// Google's web translation endpoint. Returns "" for text that is already Chinese and throws on failure.
func translateToChinese(_ text: String) async throws -> String {
    var request = URLRequest(url: URL(string: "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN&dt=t")!)
    request.httpMethod = "POST"
    request.timeoutInterval = 10
    request.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    request.httpBody = Data("q=\(encoded)".utf8)

    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw TranslationError.http(status) }
    guard let json = try JSONSerialization.jsonObject(with: data) as? [Any] else { throw TranslationError.unexpected }
    if json.count > 2, let language = json[2] as? String, language.lowercased().hasPrefix("zh") { return "" }
    guard let parts = json.first as? [Any] else { throw TranslationError.unexpected }
    let translation = parts.compactMap { ($0 as? [Any])?.first as? String }.joined()
    return translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : translation
}
