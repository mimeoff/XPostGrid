// X's newer web layout (December 2026) dropped the data-testid attributes the page scripts read posts by: a post
// is a div[role="article"][data-href] around an article[role="none"], its parts carry ids ending in -author, -time,
// -text, -counts…, and its buttons data-engagement-action. Where that layout is shown, the old testids are put back
// on X's own elements, so timeline.js and the notifications reader find posts the same way in either layout.
// Only attributes are added, and only when they differ, so X's page renders as before and the scripts' mutation
// observers settle after one round. Runs in the app's content world; returns how many posts it tagged.
globalThis.readerTagXLayout = (() => {
    const set = (element, name, value) => {
        if (element && element.getAttribute(name) !== value) element.setAttribute(name, value);
    };
    const testid = (element, value) => {
        // An element of X's that has a testid of its own keeps it.
        if (element && (!element.hasAttribute('data-testid') || element.hasAttribute('data-x-reader-testid'))) {
            set(element, 'data-testid', value);
            set(element, 'data-x-reader-testid', '');
        }
    };
    const pressed = button => button?.getAttribute('aria-pressed') === 'true';
    const ownButton = container => container?.matches('button') ? container : container?.querySelector('button');

    // X's page as it first comes has an inline script beside each time, with the time itself in it (it writes the
    // "6 h" shown): that time is kept on the element, which has no datetime of its own in this layout.
    function stamp(time) {
        const script = Array.from((time.parentElement || time).querySelectorAll('script'))
            .find(element => /"timestamp":\d/.test(element.textContent));
        const ms = Number(/"timestamp":(\d+)/.exec(script?.textContent || '')?.[1]);
        if (ms) set(time, 'data-x-reader-datetime', new Date(ms).toISOString());
    }

    // A post's header: the author's name and handle, and its time (a link to the post, or a plain span in a quote).
    function tagHeader(header, time) {
        testid(header, 'User-Name');
        const image = header.querySelector('img[alt^="@"]');
        const avatar = (image?.closest('a') || image)?.parentElement;
        if (avatar && !avatar.contains(time)) testid(avatar, 'Tweet-User-Avatar');
        for (const badge of header.querySelectorAll('[aria-haspopup="dialog"]')) {
            if (badge.querySelector('svg')) testid(badge, 'icon-verified');
        }
        if (time) {
            set(time, 'data-x-reader-time', '');
            stamp(time);
        }
    }

    function tagAvatars(root) {
        for (const image of root.querySelectorAll('a[href] img[alt^="@"]')) {
            const link = image.closest('a');
            const handle = link.getAttribute('href').replace(/^\//, '');
            if (/^[A-Za-z0-9_]{1,15}$/.test(handle)) testid(link, 'UserAvatar-Container-' + handle);
        }
    }

    function tagActions(article) {
        const reply = article.querySelector('[data-engagement-action="reply"]');
        // X's notifications show the buttons without the role="group" its timeline gives them.
        if (reply?.parentElement) set(reply.parentElement, 'data-x-reader-actions', '');
        testid(ownButton(reply), 'reply');
        const repost = ownButton(article.querySelector('[data-engagement-action="retweet"]'));
        testid(repost, pressed(repost) ? 'unretweet' : 'retweet');
        const like = ownButton(article.querySelector('[data-engagement-action="like"]'));
        testid(like, pressed(like) ? 'unlike' : 'like');
        const bookmark = ownButton(article.querySelector('[data-engagement-action="bookmark"]'));
        testid(bookmark, pressed(bookmark) ? 'removeBookmark' : 'bookmark');
        testid(ownButton(article.querySelector('[data-engagement-action="share"]')), 'share');
        return reply?.parentElement || null;
    }

    function tagMedia(scope) {
        for (const media of scope.querySelectorAll('a[data-engagement-action="media"]')) {
            if (!media.querySelector('video')) testid(media, 'tweetPhoto');
        }
        for (const video of scope.querySelectorAll('video')) {
            testid(video.closest('[data-press-control][role="group"]') || video.parentElement, 'videoComponent');
        }
    }

    function tagQuote(frame) {
        const header = frame.querySelector('[data-anchor-to-hovered-child]')?.parentElement;
        if (header) tagHeader(header, header.querySelector(':scope > span [id]'));
        const text = Array.from(frame.querySelectorAll('[lang]')).find(element => !header?.contains(element));
        testid(text, 'tweetText');
        tagMedia(frame);
    }

    function tagPost(wrapper) {
        const article = wrapper.querySelector(':scope > article');
        if (!article) return false;
        testid(article, 'tweet');
        const author = article.querySelector('[id$="-author"]');
        const time = article.querySelector('a[id$="-time"]');
        if (author) {
            let header = author.parentElement;
            while (header && header !== article && time && !header.contains(time)) header = header.parentElement;
            if (header && header !== article) tagHeader(header, time);
        }
        const text = article.querySelector('span[id$="-text"]');
        if (text) {
            testid(text, 'tweetText');
            const lang = text.closest('[lang]')?.getAttribute('lang');
            if (lang) set(text, 'lang', lang);
            const more = Array.from(text.parentElement?.children || []).find(element => element.matches('button'));
            testid(more, 'tweet-text-show-more-link');
        }
        testid(article.querySelector('[id$="-social"]'), 'socialContext');
        const actions = tagActions(article);
        const quotes = Array.from(article.querySelectorAll('[data-slot="embedded-tweet-frame"]'));
        quotes.forEach(tagQuote);
        const inQuote = element => quotes.some(frame => frame.contains(element));
        // The "…" menu in the header: the one menu button outside the buttons below the post and its attachments.
        const caret = Array.from(article.querySelectorAll('button[data-slot="xds-menu-trigger"][aria-haspopup="menu"]'))
            .find(button => !actions?.contains(button) && !inQuote(button) && !button.closest('[id$="-attachments"]'));
        testid(caret, 'caret');
        const attachments = article.querySelector('[id$="-attachments"]');
        if (attachments) {
            tagMedia(attachments);
            const link = Array.from(attachments.querySelectorAll('a[target="_blank"]'))
                .find(anchor => anchor.querySelector('img') && !inQuote(anchor));
            testid(link?.parentElement, 'card.wrapper');
        }
        tagAvatars(article);
        return true;
    }

    // A notification of X's ("A and 49 others followed you"): a link around an article, with its icon first.
    function tagNotification(article) {
        testid(article, 'notification');
        tagAvatars(article);
        for (const text of article.querySelectorAll('[lang]')) testid(text, 'tweetText');
        const dot = Array.from(article.querySelectorAll('span[aria-hidden="true"]')).find(span => span.textContent.trim() === '·');
        const time = dot?.nextElementSibling;
        if (time) {
            set(time, 'data-x-reader-time', '');
            stamp(time);
        }
    }

    const posts = '[role="article"][data-href]';
    const notifications = '[role="link"][data-href]:not([data-slot="embedded-tweet-frame"]) > article';

    return () => {
        // X's own testids are there: the older layout, nothing to do.
        if (document.querySelector('[data-testid="primaryColumn"]:not([data-x-reader-testid])')) return 0;
        const main = document.querySelector('main');
        if (!main) return 0;
        const column = main.querySelector(':scope > div') || main;
        testid(column, 'primaryColumn');
        for (const link of document.querySelectorAll('header a[href], nav a[href]')) {
            const icon = link.querySelector('svg[data-icon]')?.getAttribute('data-icon') || '';
            if (/^icon-person(-fill)?$/.test(icon) && /^\/[A-Za-z0-9_]{1,15}$/.test(link.getAttribute('href'))) {
                testid(link, 'AppTabBar_Profile_Link');
            }
        }
        // In a narrow window (the notifications reader's page is 600 points wide) X renders its list outside main.
        const scope = main.querySelector(posts + ', ' + notifications) ? main : document.body;
        let tagged = 0;
        for (const wrapper of scope.querySelectorAll(posts)) {
            if (tagPost(wrapper)) tagged++;
        }
        for (const article of scope.querySelectorAll(notifications)) {
            if (!article.closest('[data-testid="tweet"]')) tagNotification(article);
        }
        return tagged;
    };
})();
