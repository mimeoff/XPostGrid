import Foundation
import WebKit

/// The page scripts run in their own content world, apart from X's own scripts.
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

/// Gives timeline.js its messaging API: send and invoke go to the app, on receives what the app sends.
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
/// Runs in X's own page: X's API responses carry each post's video files (the page itself only has a temporary
/// blob: address), so they are collected from there and handed to the reader's script as a DOM event.
let videoScript = #"""
(() => {
    const pick = info => {
        const variants = Array.isArray(info.variants) ? info.variants : [];
        const mp4 = variants.filter(item => item.content_type === 'video/mp4')
            .sort((a, b) => (b.bitrate || 0) - (a.bitrate || 0))[0];
        const hls = variants.find(item => item.content_type === 'application/x-mpegURL');
        return { mp4: mp4?.url || null, hls: hls?.url || null };
    };
    const scan = data => {
        const found = {};
        const walk = (node, depth) => {
            if (!node || typeof node !== 'object' || depth > 80) return;
            if (Array.isArray(node)) {
                for (const item of node) walk(item, depth + 1);
                return;
            }
            const media = node.extended_entities?.media;
            if (typeof node.id_str === 'string' && Array.isArray(media)) {
                const videos = media.filter(item => item?.video_info).map(item => {
                    const ratio = item.video_info.aspect_ratio;
                    return {
                        gif: item.type === 'animated_gif',
                        poster: item.media_url_https || null,
                        aspect: Array.isArray(ratio) && ratio[1] ? ratio[0] / ratio[1] : null,
                        ...pick(item.video_info)
                    };
                }).filter(item => item.mp4 || item.hls);
                if (videos.length) found[node.id_str] = videos;
            }
            for (const key in node) walk(node[key], depth + 1);
        };
        walk(data, 0);
        if (Object.keys(found).length) {
            document.dispatchEvent(new CustomEvent('xpostgrid:videos', { detail: JSON.stringify(found) }));
        }
    };
    const relevant = url => typeof url === 'string' && /\/i\/api\/|\/graphql\//.test(url);

    const fetch = window.fetch;
    window.fetch = function (...args) {
        const result = fetch.apply(this, args);
        result.then(response => {
            if (relevant(response.url) && (response.headers.get('content-type') || '').includes('json')) {
                response.clone().json().then(scan, () => {});
            }
        }, () => {});
        return result;
    };

    const send = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.send = function (...args) {
        this.addEventListener('load', () => {
            try {
                if (!relevant(this.responseURL)) return;
                if (this.responseType === 'json') scan(this.response);
                else if (this.responseType === '' || this.responseType === 'text') scan(JSON.parse(this.responseText));
            } catch {}
        });
        return send.apply(this, args);
    };
})();
"""#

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
