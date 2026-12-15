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
        // What X's page shows a moment after a post, so that a card read before would grow when it came: the post's
        // photos and their shapes, the post it quotes (whose photos are here too), its link preview's picture.
        const photos = {};
        const quotes = {};
        const links = {};
        // Profile pictures by handle: X renders a post's picture a moment after the post, so a post copied at once
        // (and gone from X's page before the picture came) would have none.
        const avatars = {};
        // An X article's cover by its post's id: the page loads it only once it is seen, and X's page is not.
        const covers = {};
        // How each person stands with the signed-in account, by handle, as X says it with every user it sends:
        // whether the account follows them, and they it.
        const ties = {};
        // Each post's view count, by its id: X's timeline no longer shows it on the post.
        const views = {};
        // Posts that are replies, by their id: who wrote it, to whom, when, and how it was received; and each
        // person's name, for those answered. For the app's record of the signed-in account's replies
        // (ReplyLog.swift), which keeps only its own.
        const replies = {};
        const names = {};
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
            const name = node.core?.name || node.legacy?.name;
            if (typeof handle === 'string' && typeof name === 'string') names[handle.toLowerCase()] = name;
            const post = node.legacy;
            const by = node.core?.user_results?.result?.core?.screen_name
                || node.core?.user_results?.result?.legacy?.screen_name;
            if (typeof node.rest_id === 'string' && typeof by === 'string'
                && typeof post?.in_reply_to_status_id_str === 'string' && typeof post.in_reply_to_screen_name === 'string') {
                replies[node.rest_id] = {
                    by: by.toLowerCase(), to: post.in_reply_to_screen_name.toLowerCase(),
                    at: Date.parse(post.created_at) / 1000 || 0,
                    replies: post.reply_count || 0, reposts: (post.retweet_count || 0) + (post.quote_count || 0),
                    likes: post.favorite_count || 0, views: Number(node.views?.count) || 0
                };
            }
            if (typeof handle === 'string') {
                // X's newer users carry relationship_perspectives (a tie it leaves out is false), older ones say it in
                // legacy; a user with neither says nothing about it.
                const perspectives = node.relationship_perspectives;
                const following = perspectives ? Boolean(perspectives.following) : node.legacy?.following;
                const followedBy = perspectives ? Boolean(perspectives.followed_by) : node.legacy?.followed_by;
                if (typeof following === 'boolean' || typeof followedBy === 'boolean') {
                    ties[handle.toLowerCase()] = { following: Boolean(following), followedBy: Boolean(followedBy) };
                }
            }
            if (typeof node.rest_id === 'string' && typeof node.views?.count === 'string' && /^\d+$/.test(node.views.count)) {
                views[node.rest_id] = Number(node.views.count);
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
                const stills = media.filter(item => item?.type === 'photo' && typeof item.media_url_https === 'string')
                    .map(item => ({
                        url: item.media_url_https,
                        aspect: item.original_info?.height > 0 ? item.original_info.width / item.original_info.height : null
                    }));
                if (stills.length) photos[node.id_str] = stills;
            }
            if (typeof node.id_str === 'string' && typeof node.quoted_status_id_str === 'string') {
                quotes[node.id_str] = node.quoted_status_id_str;
            }
            const card = node.card?.legacy;
            if (typeof node.rest_id === 'string' && Array.isArray(card?.binding_values)) {
                const values = Object.fromEntries(card.binding_values.map(item => [item?.key, item?.value?.image_value]));
                const image = ['summary_photo_image_large', 'photo_image_full_size_large', 'thumbnail_image_large',
                    'player_image_large'].map(key => values[key]).find(value => typeof value?.url === 'string');
                if (image) {
                    // As X's page shows it: a large picture at 1.91:1, a small one square.
                    const large = /large|player/.test(card.name || '') || Boolean(values.summary_photo_image_large);
                    links[node.rest_id] = { url: image.url, aspect: large ? 1.91 : 1 };
                }
            }
            for (const key in node) walk(node[key], depth + 1);
        };
        walk(data, 0);
        if (Object.keys(found).length) {
            document.dispatchEvent(new CustomEvent('xpostgrid:videos', { detail: JSON.stringify(found) }));
        }
        if (Object.keys(photos).length || Object.keys(quotes).length || Object.keys(links).length) {
            document.dispatchEvent(new CustomEvent('xpostgrid:media', { detail: JSON.stringify({ photos, quotes, links }) }));
        }
        if (Object.keys(covers).length) {
            document.dispatchEvent(new CustomEvent('xpostgrid:covers', { detail: JSON.stringify(covers) }));
        }
        if (Object.keys(avatars).length) {
            document.dispatchEvent(new CustomEvent('xpostgrid:avatars', { detail: JSON.stringify(avatars) }));
        }
        if (Object.keys(views).length) {
            document.dispatchEvent(new CustomEvent('xpostgrid:views', { detail: JSON.stringify(views) }));
        }
        if (Object.keys(ties).length) {
            document.dispatchEvent(new CustomEvent('xpostgrid:ties', { detail: JSON.stringify(ties) }));
        }
        if (Object.keys(replies).length) {
            const people = {};
            for (const reply of Object.values(replies)) {
                people[reply.to] = { name: names[reply.to] || null, avatar: avatars[reply.to] || null };
            }
            document.dispatchEvent(new CustomEvent('xpostgrid:replies', { detail: JSON.stringify({ replies, people }) }));
        }
    };
    const relevant = url => typeof url === 'string' && /\/i\/api\/|\/graphql\//.test(url);

    // People and their ties to the signed-in account, for the app's record of who follows it and whom it follows
    // (RelationStore.swift): X's lists of an account's followers, verified followers and following, and a profile as
    // X loads it. Each person says whether they follow the viewer and whether the viewer follows them.
    const relationLists = { Followers: 'followers', Following: 'following', BlueVerifiedFollowers: 'verified' };
    const person = user => {
        const handle = user?.core?.screen_name || user?.legacy?.screen_name;
        if (typeof user?.rest_id !== 'string' || typeof handle !== 'string') return null;
        const sees = user.relationship_perspectives || {};
        const bool = (...values) => { const value = values.find(item => typeof item === 'boolean'); return value ?? null; };
        const count = (...values) => values.find(item => Number.isFinite(item)) ?? null;
        return {
            id: user.rest_id,
            handle,
            name: String(user.core?.name || user.legacy?.name || ''),
            avatar: String(user.avatar?.image_url || user.legacy?.profile_image_url_https || ''),
            bio: String(user.profile_bio?.description ?? user.legacy?.description ?? ''),
            blue: Boolean(user.is_blue_verified),
            verified: Boolean(user.verification?.verified || user.legacy?.verified),
            protected: Boolean(user.privacy?.protected ?? user.legacy?.protected),
            followers: count(user.relationship_counts?.followers, user.legacy?.followers_count),
            following: count(user.relationship_counts?.following, user.legacy?.friends_count),
            followsViewer: bool(sees.followed_by, user.legacy?.followed_by),
            viewerFollows: bool(sees.following, user.legacy?.following)
        };
    };
    const relations = (data, url) => {
        const operation = /\/graphql\/[^/?]+\/(\w+)/.exec(url || '')?.[1];
        const list = relationLists[operation];
        if (!list && operation !== 'UserByScreenName') return;
        let variables = {};
        try { variables = JSON.parse(new URL(url).searchParams.get('variables') || '{}'); } catch {}
        const users = [];
        if (list) {
            const walk = (node, depth) => {
                if (!node || typeof node !== 'object' || depth > 40) return;
                if (Array.isArray(node)) return node.forEach(item => walk(item, depth + 1));
                if (typeof node.entryId === 'string' && node.entryId.startsWith('user-')) {
                    const found = person(node.content?.itemContent?.user_results?.result);
                    if (found) users.push(found);
                    return;
                }
                for (const key in node) walk(node[key], depth + 1);
            };
            walk(data, 0);
        } else {
            const found = person(data?.data?.user?.result);
            if (found) users.push(found);
        }
        if (!users.length) return;
        document.dispatchEvent(new CustomEvent('xpostgrid:relations', { detail: JSON.stringify({
            list: list || 'profile',
            owner: typeof variables.userId === 'string' ? variables.userId : null,
            first: !variables.cursor,
            users
        }) }));
    };

    const fetch = window.fetch;
    window.fetch = function (...args) {
        const result = fetch.apply(this, args);
        result.then(response => {
            if (relevant(response.url) && (response.headers.get('content-type') || '').includes('json')) {
                response.clone().json().then(data => {
                    scan(data);
                    relations(data, response.url);
                }, () => {});
            }
        }, () => {});
        return result;
    };

    // X's video player sometimes fetches the same one or two segments of a video in the hidden page over and over,
    // hundreds of times a second, until the page is reloaded; its cause is not known yet. A segment asked for more
    // than `segmentLimit` times in `segmentWindow` ms is held back for `segmentHold` ms: its request is never sent,
    // so the player waits on it (and gives up in its own time) instead of asking again at once. A video played
    // through, looped or sought asks for a segment a few times at most in that window. Each time a segment is held,
    // the page reports it (and the stack that asked), for the app's log.
    const segmentLimit = 8, segmentWindow = 10000, segmentHold = 60000;
    const segmentAsks = new Map(); // segment address without its query -> times asked, as ms timestamps
    const segmentHeld = new Map(); // segment address -> held until
    const segmentKey = url => {
        const text = String(url || '');
        return /^https:\/\/video\.twimg\.com\/.*\.(?:m4s|ts|mp4)(?:\?|$)/.test(text) ? text.replace(/\?.*/, '') : null;
    };
    const holdSegment = key => {
        const now = Date.now();
        if ((segmentHeld.get(key) || 0) > now) return true;
        const asks = (segmentAsks.get(key) || []).filter(time => now - time < segmentWindow);
        asks.push(now);
        segmentAsks.set(key, asks);
        if (segmentAsks.size > 500) segmentAsks.delete(segmentAsks.keys().next().value);
        if (asks.length <= segmentLimit) return false;
        segmentHeld.set(key, now + segmentHold);
        segmentAsks.delete(key);
        document.dispatchEvent(new CustomEvent('xpostgrid:segment-loop', { detail: JSON.stringify({
            segment: key.split('/').slice(-4).join('/'),
            hidden: document.documentElement.classList.contains('x-reader-native'),
            videos: document.querySelectorAll('video').length,
            stack: (new Error().stack || '').split('\n').slice(1, 10).join(' <- ').slice(0, 1500)
        }) }));
        return true;
    };
    const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (...args) {
        this.__xpostgridSegment = segmentKey(args[1]);
        return open.apply(this, args);
    };

    const send = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.send = function (...args) {
        if (this.__xpostgridSegment && holdSegment(this.__xpostgridSegment)) return;
        this.addEventListener('load', () => {
            try {
                if (!relevant(this.responseURL)) return;
                const data = this.responseType === 'json' ? this.response
                    : this.responseType === '' || this.responseType === 'text' ? JSON.parse(this.responseText) : null;
                if (!data) return;
                scan(data);
                relations(data, this.responseURL);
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
