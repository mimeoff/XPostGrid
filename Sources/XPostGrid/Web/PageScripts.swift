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
/// blob: address), profile pictures and article covers, so they are collected from there and handed to the
/// reader's script as DOM events.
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
        // Profile pictures by handle: X renders a post's picture a moment after the post, so a post copied at once
        // (and gone from X's page before the picture came) would have none.
        const avatars = {};
        // An X article's cover by its post's id: the page loads it only once it is seen, and X's page is not.
        const covers = {};
        const walk = (node, depth) => {
            if (!node || typeof node !== 'object' || depth > 80) return;
            if (Array.isArray(node)) {
                for (const item of node) walk(item, depth + 1);
                return;
            }
            const handle = node.core?.screen_name || node.legacy?.screen_name;
            const avatar = node.avatar?.image_url || node.legacy?.profile_image_url_https;
            if (typeof handle === 'string' && typeof avatar === 'string' && avatar.startsWith('https://')) {
                avatars[handle.toLowerCase()] = avatar;
            }
            const cover = node.article?.article_results?.result?.cover_media?.media_info;
            if (typeof node.rest_id === 'string' && typeof cover?.original_img_url === 'string' &&
                cover.original_img_url.startsWith('https://')) {
                covers[node.rest_id] = {
                    url: cover.original_img_url,
                    aspect: cover.original_img_height > 0 ? cover.original_img_width / cover.original_img_height : null
                };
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
        if (Object.keys(covers).length) {
            document.dispatchEvent(new CustomEvent('xpostgrid:covers', { detail: JSON.stringify(covers) }));
        }
        if (Object.keys(avatars).length) {
            document.dispatchEvent(new CustomEvent('xpostgrid:avatars', { detail: JSON.stringify(avatars) }));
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
