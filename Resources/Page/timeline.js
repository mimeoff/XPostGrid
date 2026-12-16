// Runs inside X's page in the app's WKWebView content world. The app injects globalThis.readerBridge first:
// send/invoke/on for messages between this script and the app.
const bridge = globalThis.readerBridge;
// The interface language the app chose from the system language: 'zh' or 'en'.
const uiChinese = (globalThis.readerUILanguage || 'zh') === 'zh';
const L = (chinese, english) => uiChinese ? chinese : english;
const threadSuffix = L('（对话串）', ' (thread)');

const xOrigins = ['https://x.com', 'https://www.x.com'];

// Lists of people: who to follow, and an account's followers and following.
const peoplePage = path => /^\/i\/connect_people(?:\/|$)/.test(path) ||
    /^\/[A-Za-z0-9_]{1,15}\/(?:followers|following|verified_followers|followers_you_follow)\/?$/.test(path);
// The list of one's own articles, drafts and published.
const articlesPage = path => /^\/compose\/articles\/?$/.test(path);
// X's editor for one of them (not its focus mode, already a page of its own), shown without X's navigation and
// list of articles beside it: the app's sidebar and its cards of articles stand for them (see timeline.css).
const articleEditor = path => /^\/compose\/articles\/edit\/\d+\/?$/.test(path);
// X's analytics (in the creator studio): its tabs (overview, audience, content…) go to the app's top bar.
const analyticsPage = path => /^\/i\/account_analytics(?:\/|$)/.test(path);
// First parts of X's paths that are pages of X's own, not accounts.
const xPages = new Set(['home', 'explore', 'notifications', 'messages', 'search', 'settings', 'i', 'compose', 'login',
    'logout', 'signup', 'tos', 'privacy', 'jobs', 'hashtag', 'intent', 'share', 'account', 'bookmarks', 'lists',
    'communities', 'premium', 'jf', 'grok', 'chat']);
// A profile with its posts, replies, reposts or articles (its media are a grid of pictures, left as X shows them).
const profilePage = path => {
    const match = /^\/([A-Za-z0-9_]{1,15})(?:\/(?:with_replies|reposts|articles|highlights|superfollows))?\/?$/.exec(path);
    return Boolean(match) && !xPages.has(match[1].toLowerCase());
};
// Pages whose cards are web cards even while native cards are on: the app draws posts only.
const webCardsPage = path => /^\/notifications(?:\/|$)/.test(path) || peoplePage(path) || articlesPage(path);
if (xOrigins.includes(location.origin) && window === window.top) {
    window.addEventListener('DOMContentLoaded', startReader, { once: true });
}

function startReader() {
    const panel = document.createElement('section');
    panel.id = 'x-reader-panel';
    panel.setAttribute('aria-label', L('X 帖子卡片', 'X post cards'));
    panel.hidden = true;

    const grid = document.createElement('div');
    grid.className = 'x-reader-grid';
    const loadStatus = document.createElement('p');
    loadStatus.className = 'x-reader-load-status';
    loadStatus.setAttribute('role', 'status');
    // A profile's own card above its posts (web cards; the native cards draw their own from the same reading).
    const profileHeader = document.createElement('div');
    profileHeader.className = 'x-reader-profile';
    profileHeader.hidden = true;
    let profile = null;
    panel.append(profileHeader, grid, loadStatus);
    document.body.append(panel);

    let enabled = true;
    let timelineKey = '';
    let scheduled = false;
    let loadTimer;
    // Loads are spaced out: X's page is scrolled for the cards, and rapid, regular scrolling through many screens
    // is traffic no reader makes (and counts views of posts nobody saw). A load starts at least this long after the
    // last one ended.
    const loadGap = 3000;
    let lastLoadEnded = 0;
    let gapTimer;
    let loading = false;
    // True from the moment X routes to /compose/ over the cards until its last dialog has gone.
    let composerOverlay = false;
    // Card count at the last automatic fill, so an exhausted timeline is not retried endlessly.
    let autoFillCount = -1;
    // While a newly opened timeline has no posts yet, the cards layer shows a loading line instead of X's page.
    let timelineStarted = 0;
    let waitingShown = false;
    let waitingTimer;
    const cards = new Map();
    // Cards copied on this timeline so far, including evicted ones (cards.size stops growing once cards are evicted).
    let cardsAdded = 0;
    // With native cards the app keeps every post it was sent, so the hidden web cards are capped: the oldest ones
    // that X no longer shows and the app is not showing are removed. Their positions on X's page are kept, to bring
    // them back when they are scrolled to again or one of their buttons is used.
    const maxNativeCards = 60;
    const evicted = new Map(); // post path -> its position on X's page
    // The bottom of the lowest post copied on this timeline, on X's page: loading more goes on from there.
    let copiedBottom = 0;
    let nativeShown = new Set(); // post paths on screen in the app
    // Changes whenever the cards start over, so the app drops the posts it kept from before.
    let feedSession = '';
    const newFeedSession = () => { feedSession = Math.random().toString(36).slice(2); };
    newFeedSession();
    // Every post path in a card, mapped to its card's entry; a conversation thread shares one entry.
    const postGroups = new Map();
    const toolbarControls = new Map();
    let nativeStudioClick = false;
    let lastTopics = '';
    let moreRequest;
    let sidebarMenu;
    let triedMore = false;
    let lastMore = '';
    let lastNav = '';
    const dropdownSelector = '[role="menu"], [data-testid="Dropdown"]';
    const dirtyCards = new WeakSet();
    const cardSizes = new ResizeObserver(positionCards);

    // Notification and people cards are shown one after another, each fading in, rather than a page of them at
    // once: X hands over its cells in batches, and a batch appearing together jumped the whole grid.
    const revealQueue = [];
    let revealTimer;
    // X's notification element -> its card's key, to know a notification X changed in place.
    const notificationKeys = new WeakMap();
    const revealInterval = 45;
    // A card goes where X has its item, when it is revealed. A notification goes by its time, newest first, as X
    // orders them (X adds new ones at the top, and may have opened its list part way down). Other cards go after
    // the card of the item before them in X's order, or before the one after it (X keeps only part of its list on
    // its page, so an item's neighbours are looked for on both sides).
    function queueCard(card, order, index) {
        revealQueue.push({ card, order, index });
        if (!revealTimer) revealTimer = setTimeout(revealNext, 0);
    }
    function placeCard(card, order, index) {
        const time = Number(card.dataset.xReaderTime);
        if (time) {
            // The notification cards are in order: the first one older than this goes after it.
            const list = grid.children;
            let low = 0, high = list.length;
            while (low < high) {
                const middle = (low + high) >> 1;
                if (Number(list[middle].dataset.xReaderTime) >= time) low = middle + 1; else high = middle;
            }
            return grid.insertBefore(card, list[low] || null);
        }
        const placed = i => {
            const key = order[i].key;
            const other = key && (cards.get(key) || postGroups.get(key))?.card;
            return other !== card && other?.parentNode === grid ? other : null;
        };
        for (let i = index - 1; i >= 0; i--) {
            const previous = placed(i);
            if (previous) return previous.after(card);
        }
        for (let i = index + 1; i < order.length; i++) {
            const next = placed(i);
            if (next) return next.before(card);
        }
        grid.append(card);
    }
    function revealNext() {
        revealTimer = undefined;
        const next = revealQueue.shift();
        if (!next) {
            // The last one is in: the grid may now reach the end, where X is asked for more.
            scheduleSync();
            return;
        }
        const { card, order, index } = next;
        card.classList.add('x-reader-entering');
        card.addEventListener('animationend', () => card.classList.remove('x-reader-entering'), { once: true });
        placeCard(card, order, index);
        cardSizes.observe(card, { box: 'border-box' });
        revealTimer = setTimeout(revealNext, revealInterval);
    }
    function clearRevealQueue() {
        revealQueue.length = 0;
        clearTimeout(revealTimer);
        revealTimer = undefined;
    }

    function publishToolbar(entries) {
        toolbarControls.clear();
        const items = [];
        for (const { control, row, ...item } of entries) {
            if (!item.label || toolbarControls.has(item.id) || item.id.length > 1024) continue;
            toolbarControls.set(item.id, control);
            items.push(item);
        }
        const snapshot = JSON.stringify(items);
        if (snapshot === lastTopics) return;
        lastTopics = snapshot;
        bridge.send('reader:topics', items);
    }

    function nativeDropdowns() {
        return Array.from(document.querySelectorAll(dropdownSelector))
            .filter(menu => !panel.contains(menu) && menu.getClientRects().length > 0);
    }

    function publishMore(labels) {
        const snapshot = JSON.stringify(labels);
        if (snapshot === lastMore) return;
        lastMore = snapshot;
        bridge.send('reader:more-items', labels);
    }

    function openMore(label) {
        if (moreRequest || sidebarMenu) return;
        const trigger = document.querySelector('[data-testid="AppTabBar_More_Menu"], [data-testid="AppTabBar_More_Menu_Button"]');
        if (!trigger) {
            if (label) bridge.send('reader:native-nav-unavailable');
            return;
        }

        triedMore = true;
        const request = { label, trigger, before: new Set(nativeDropdowns()) };
        moreRequest = request;
        trigger.click();
        scheduleSync();
        // The startup read (no label) waits longer: X can take a few seconds to show the menu while it is still
        // loading, and a menu that appears after the request was dropped would stay open over the cards.
        setTimeout(() => {
            if (moreRequest !== request) return;
            moreRequest = undefined;
            if (label) bridge.send('reader:native-nav-unavailable');
        }, label ? 900 : 6000);
    }

    function dismissMore(menu, trigger) {
        menu.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', bubbles: true }));
        requestAnimationFrame(() => {
            if (menu.isConnected && menu.getClientRects().length > 0 && trigger.isConnected) trigger.click();
            menu.removeAttribute('data-x-reader-sidebar-menu');
            if (sidebarMenu === menu) sidebarMenu = undefined;
            scheduleSync();
        });
    }

    function syncMore() {
        const menus = nativeDropdowns();
        if (!moreRequest) {
            if (!triedMore && !menus.length && !document.querySelector('[role="dialog"]')) openMore();
            return;
        }

        const request = moreRequest;
        const actionSelector = '[role="menuitem"], [role="link"], a[href], button, [role="button"]';
        for (const menu of menus.filter(node => !request.before.has(node))) {
            const labeled = Array.from(menu.querySelectorAll(actionSelector)).filter(control =>
                control.getClientRects().length > 0 &&
                !control.parentElement?.closest(actionSelector) &&
                !control.matches(':disabled, [aria-disabled="true"]')
            ).map(control => ({
                control,
                label: (control.getAttribute('aria-label') || control.innerText || '').replace(/\s+/g, ' ').trim().slice(0, 160)
            })).filter(({ label }) => label).slice(0, 40);
            if (!labeled.length) continue;

            moreRequest = undefined;
            const uniqueEntries = labeled.filter(({ control, label }) => {
                const link = control.closest('a[href]') || control.querySelector('a[href]');
                const url = link && URL.parse(link.href);
                const isListsRoute = xOrigins.includes(url?.origin) && /^\/i\/lists\/?$/.test(url.pathname);
                const isListsLabel = /^(列表|清單|清单|リスト|lists)$/i.test(label);
                return !isListsRoute && !isListsLabel;
            });
            publishMore([...new Set(uniqueEntries.map(({ label }) => label))]);
            const selection = labeled.find(({ label }) => label === request.label);
            if (selection) {
                if (studioTitle.test(selection.label)) {
                    const link = selection.control.closest('a[href]') || selection.control.querySelector('a[href]');
                    bridge.invoke('reader:open-studio', link?.href).then(opened => {
                        if (!opened && selection.control.isConnected) selection.control.click();
                    }).catch(() => {
                        if (selection.control.isConnected) selection.control.click();
                    });
                } else {
                    selection.control.click();
                }
            } else {
                sidebarMenu = menu;
                menu.setAttribute('data-x-reader-sidebar-menu', '');
                dismissMore(menu, request.trigger);
                if (request.label) bridge.send('reader:native-nav-unavailable');
            }
            return;
        }
    }

    // X's own left navigation, which the app's sidebar mirrors: X changes it from time to time (and per account),
    // so it is read rather than assumed. An item's badge is its unread count, if X shows one.
    function syncNav() {
        const items = [];
        for (const link of document.querySelectorAll('header[role="banner"] nav a[href]')) {
            const url = URL.parse(link.href);
            if (!xOrigins.includes(url?.origin) || items.some(item => item.path === url.pathname)) continue;
            const lines = link.innerText.split('\n').map(line => line.trim()).filter(Boolean);
            const count = line => /^\d[\d,.]*\+?$/.test(line);
            // While a dialog is open X hides its navigation's text, and only the labels for screen readers are left
            // (worded differently): the sidebar keeps what it shows until the text is back.
            const label = lines.find(line => !count(line));
            if (!label) return;
            items.push({
                label: label.slice(0, 60),
                path: url.pathname,
                badge: lines.find(count) || '',
                profile: link.dataset.testid === 'AppTabBar_Profile_Link'
            });
        }
        if (!items.length || items.length > 30) return;
        const snapshot = JSON.stringify(items);
        if (snapshot === lastNav) return;
        lastNav = snapshot;
        bridge.send('reader:nav-items', items);
    }

    let readerTheme = 'light';

    function sync() {
        document.documentElement.classList.toggle('x-reader-analytics-page',
            /^\/i\/(?:account_analytics|analytics)(?:\/|$)/.test(location.pathname));
        // X's newer layout gets the testids this script reads posts by (see x-layout.js).
        globalThis.readerTagXLayout?.();
        syncMore();
        syncNav();
        const primary = document.querySelector('[data-testid="primaryColumn"]');
        const notifications = /^\/notifications(?:\/|$)/.test(location.pathname);
        const people = peoplePage(location.pathname);
        const articles = articlesPage(location.pathname);
        // These are shown as web cards even with native cards on (see timeline.css).
        document.documentElement.classList.toggle('x-reader-web-cards-page', webCardsPage(location.pathname));
        // The notifications' and the people cards have sizes of their own (see timeline.css).
        document.documentElement.classList.toggle('x-reader-notifications-page', notifications);
        document.documentElement.classList.toggle('x-reader-people-page', people);
        document.documentElement.classList.toggle('x-reader-articles-page', articles);
        document.documentElement.classList.toggle('x-reader-article-editor', enabled && articleEditor(location.pathname));
        const onProfile = profilePage(location.pathname);
        const timeline = notifications || people || articles || onProfile || /^\/home\/?$/.test(location.pathname);
        // X can render the studio as a dialog over the timeline or as a standalone page.
        // X's questions before deleting or unfollowing are alert dialogs, shown over the cards as the others are.
        const dialogs = Array.from(document.querySelectorAll('[role="dialog"], [role="alertdialog"], [data-testid="sheetDialog"], [data-testid="modal"]')).filter(node => node.getClientRects().length);
        // A reply or new-post composer opened over the timeline (/compose/...) is shown above the cards,
        // which stay in place so the reader returns to the same spot after it closes. X changes the URL
        // before its dialog renders and keeps the dialog briefly after leaving /compose/, so the cards stay
        // visible across both gaps instead of flashing the native page.
        // X's article editor (/compose/articles) is a page of its own, not a dialog over the timeline.
        if (/^\/compose\/(?!articles(?:\/|$))/.test(location.pathname)) {
            composerOverlay = enabled && Boolean(timelineKey) && cards.size > 0;
        } else if (!dialogs.length) {
            composerOverlay = false;
        }
        // A menu opened from a card (…, repost, share) floats above the cards the same way, until it and any
        // dialog it opened (report, embed…) are gone; X renders it a moment after the click.
        if (menuOpenedAt && !floating('menu') && !dialogs.length &&
            Date.now() - menuOpenedAt > 1000) {
            menuOpenedAt = 0;
        }
        if (deletingArticle) settleDeletedArticle();
        if (floating('alertdialog')) {
            alertOpen = true;
        } else if (alertOpen) {
            alertOpen = false;
            alertClosedAt = Date.now();
        }
        if (alertClosedAt && Date.now() - alertClosedAt < 800 && floating('menu')) {
            alertClosedAt = 0;
            document.querySelector('main [aria-haspopup="menu"][aria-expanded="true"]')?.click();
        }
        const overlay = composerOverlay || (menuOpenedAt > 0 && timeline);
        // A menu or question that never came (or closed without changing the page) is let go of on time, not at
        // the page's next change: the cards are not refreshed while it is up.
        if (menuOpenedAt && !menuCheck) {
            menuCheck = setTimeout(() => {
                menuCheck = 0;
                scheduleSync();
            }, Math.max(50, menuOpenedAt + 1050 - Date.now()));
        }
        document.documentElement.classList.toggle('x-reader-composer-open', overlay);
        if (!overlay) pauseCoveredVideos();
        if (overlay) {
            finishLoading();
            panel.hidden = false;
            return;
        }
        const studio = enabled ? studioTools([...dialogs, ...(timeline ? [] : [primary, document.querySelector('main'), document.body])]) : [];

        syncProfile(onProfile && !studio.length);
        const analytics = enabled && !studio.length && analyticsPage(location.pathname);
        const analyticsTabs = analytics ? document.querySelector('main [role="tablist"]') : null;
        for (const list of document.querySelectorAll('[data-x-reader-toolbar-tabs]')) {
            if (list !== analyticsTabs) list.removeAttribute('data-x-reader-toolbar-tabs');
        }
        analyticsTabs?.setAttribute('data-x-reader-toolbar-tabs', '');
        // X keeps room beside its analytics for a column it does not show there, behind a rule: the analytics
        // take the width.
        const main = document.querySelector('main');
        for (let node = analyticsTabs?.parentElement; node && node !== main; node = node.parentElement) {
            if (node.hasAttribute('data-x-reader-analytics-column')) break;
            if (getComputedStyle(node).borderRightWidth !== '0px' && node.getBoundingClientRect().width > 600) {
                node.setAttribute('data-x-reader-analytics-column', '');
                node.parentElement?.setAttribute('data-x-reader-analytics-column', '');
                node.parentElement?.parentElement?.setAttribute('data-x-reader-analytics-frame', '');
                break;
            }
        }
        // The audience tab's cards, in X's two columns, as one page: the app's layout for them (timeline.css).
        const audience = analytics && /\/audience\/?$/.test(location.pathname)
            ? Array.from(document.querySelectorAll('main [class*="lg:grid-cols-2"]')).find(grid => grid.querySelector('[class~="order-1"]'))
            : null;
        for (const grid of document.querySelectorAll('[data-x-reader-audience]')) {
            if (grid !== audience) grid.removeAttribute('data-x-reader-audience');
        }
        audience?.setAttribute('data-x-reader-audience', '');
        if (analytics && !analyticsTranslation) {
            // Not on every change at once: X's content tab is a long list.
            analyticsTranslation = setTimeout(() => {
                analyticsTranslation = 0;
                translateAnalytics();
            }, 120);
        }
        if (studio.length || !timeline) {
            publishToolbar(analyticsTabs ? Array.from(analyticsTabs.querySelectorAll('[role="tab"]'), tab => ({
                control: tab,
                id: topicKey(tab),
                label: topicLabel(tab).slice(0, 120),
                selected: tab.getAttribute('aria-selected') === 'true'
            })) : studio);
            panel.hidden = true;
            finishLoading();
            return;
        }

        const selectedTab = '[role="tab"][aria-selected="true"]';
        const activeTab = primary?.querySelector(selectedTab) || document.querySelector('main ' + selectedTab);
        const tabList = activeTab?.closest('[role="tablist"]');
        publishToolbar(Array.from(tabList?.querySelectorAll('[role="tab"]') || [], tab => ({
            control: tab,
            id: topicKey(tab),
            label: topicLabel(tab).slice(0, 120),
            selected: tab.getAttribute('aria-selected') === 'true'
        })));
        // After X switches theme, recopy every post still on X's page so cards drop the inverted fallback.
        const sourceTheme = pageTheme();
        const themeChanged = panel.dataset.sourceTheme !== sourceTheme;
        panel.dataset.sourceTheme = sourceTheme;
        const nextKey = location.pathname + ':' + topicKey(activeTab);
        if (nextKey !== timelineKey) {
            timelineKey = nextKey;
            timelineStarted = Date.now();
            finishLoading();
            // A new timeline loads at once; the gap is between loads of the same one.
            lastLoadEnded = 0;
            clearTimeout(gapTimer);
            gapTimer = undefined;
            cardSizes.disconnect();
            cards.clear();
            postGroups.clear();
            evicted.clear();
            copiedBottom = 0;
            cardsAdded = 0;
            newFeedSession();
            autoFillCount = -1;
            clearRevealQueue();
            grid.replaceChildren();
            if (articles) {
                const card = makeNewArticleCard();
                grid.append(card);
                cardSizes.observe(card, { box: 'border-box' });
            }
            panel.scrollTop = 0;
        }

        // The articles page has no primaryColumn: its list is in main. Nor has X's newer layout where x-layout.js
        // could not find its column.
        const column = primary || document.querySelector('main');
        if (enabled && column) {
            const panelId = activeTab?.getAttribute('aria-controls');
            const activePanel = (panelId && document.getElementById(panelId)) || column;
            const selector = articles ? '[data-testid="cellInnerDiv"]' : people ? '[data-testid="UserCell"]'
                : notifications ? 'article[data-testid="tweet"], [data-testid="notification"]' : 'article[data-testid="tweet"]';
            // First every post on X's page is measured, then the cards are written. Measuring a post right after
            // writing the previous one's card made the browser lay out the whole page again for each post, which
            // took most of a second per pass on a long timeline; this way there is one layout per pass.
            const found = [];
            // The selected tab's panel, when it has the posts; X's newer layout names no panel for its tabs.
            const source = activePanel.querySelector(selector) ? activePanel : column;
            for (const node of source.querySelectorAll(selector)) {
                if (people || articles) {
                    const person = readCell(node, people ? readPerson : readArticle);
                    // Where the person is on X's page, to bring them back for their button (see followFromCard).
                    if (person) found.push({ node, key: person.path, person, pageY: node.getBoundingClientRect().top + window.scrollY });
                    continue;
                }
                if (themeChanged) dirtyCards.add(node);
                const notification = node.matches('[data-testid="notification"]');
                if (!notification && notifications && node.closest('[data-testid="notification"]')) continue;
                const key = notification ? notificationKey(node) : postPath(node);
                const item = { node, key, notification };
                found.push(item);
                if (!key) continue;
                if (notification) {
                    const existing = cards.get(key);
                    if (!existing || existing.source.deref() !== node || dirtyCards.has(node)) {
                        item.read = readSource(node, sourceTheme, true);
                    }
                    continue;
                }
                item.links = threadLinks(node);
                // Where the post sits on X's page, to bring it back after X unloads it.
                const bounds = node.getBoundingClientRect();
                item.pageY = bounds.top + window.scrollY;
                copiedBottom = Math.max(copiedBottom, bounds.bottom + window.scrollY);
                const member = postGroups.get(key)?.members.find(candidate => candidate.path === key);
                if (!member || member.source.deref() !== node || dirtyCards.has(node)) {
                    item.read = readSource(node, sourceTheme, false);
                }
            }

            if (!found.length) reportMissedPosts(column, selector);

            // X's list keeps only part of itself on its page and places each item with a translateY of its own,
            // reusing and adding elements as it scrolls, so the elements' order is not always the list's: the
            // items are put in the list's order before their cards are placed.
            for (const item of found) item.listY = listPosition(item.node);
            found.sort((a, b) => a.listY - b.listY);

            // The previous post in X's order, so a reply drawn as connected to it joins the same card.
            let previous;
            for (const [index, { node, key, notification, links, pageY, read: readNow, person }] of found.entries()) {
                let read = readNow;
                if (!key) {
                    previous = undefined;
                    continue;
                }
                if (person) {
                    const existing = cards.get(key);
                    if (existing) {
                        existing.source = new WeakRef(node);
                        existing.card.dataset.pageY = String(pageY);
                        if (existing.signature !== person.signature) {
                            existing.signature = person.signature;
                            (articles ? displayArticle : displayPerson)(existing.card, person);
                        }
                    } else {
                        const entry = { source: new WeakRef(node), signature: person.signature };
                        if (articles) {
                            entry.card = makeArticleCard(key, () => entry.source.deref());
                            displayArticle(entry.card, person);
                        } else {
                            entry.card = makePersonCard(key, () => entry.source.deref());
                            entry.card.dataset.pageY = String(pageY);
                            displayPerson(entry.card, person);
                        }
                        cards.set(key, entry);
                        cardsAdded++;
                        queueCard(entry.card, found, index);
                    }
                    continue;
                }
                if (notification) {
                    previous = undefined;
                    let existing = cards.get(key);
                    // X changed a notification in place (more people liked a post) and moved it up: its card is
                    // the same one, updated and moved to where X has it now.
                    const oldKey = notificationKeys.get(node);
                    const old = !existing && oldKey && cards.get(oldKey);
                    if (old && old.source.deref() === node) {
                        cards.delete(oldKey);
                        cards.set(key, old);
                        old.card.dataset.xReaderKey = key;
                        old.card.dataset.xReaderTime = notificationTime(node);
                        existing = old;
                        old.card.remove();
                        queueCard(old.card, found, index);
                    }
                    notificationKeys.set(node, key);
                    if (existing) {
                        if (read && read.signature !== existing.signature) {
                            displayNotification(existing.card, node, read);
                            existing.signature = read.signature;
                        }
                        existing.source = new WeakRef(node);
                    } else {
                        const entry = { source: new WeakRef(node), signature: read.signature };
                        entry.card = makeNotificationCard(node, key, () => entry.source.deref(), () => {
                            enabled = false;
                            scheduleSync();
                        }, read);
                        cards.set(key, entry);
                        cardsAdded++;
                        queueCard(entry.card, found, index);
                    }
                    dirtyCards.delete(node);
                    continue;
                }

                let entry = postGroups.get(key);
                if (entry && links.up && previous?.down && previous.entry !== entry && entry.key === key &&
                    entry.members.length === 1) {
                    // A reply that got a card of its own before X drew the line to the post it answers joins that
                    // post's card.
                    cards.delete(key);
                    postGroups.delete(key);
                    cardSizes.unobserve(entry.card);
                    entry.card.remove();
                    entry = undefined;
                    read = read || readSource(node, sourceTheme, false);
                }
                if (!entry && links.up && previous?.down) entry = previous.entry;
                if (!entry) {
                    entry = { key, members: [] };
                    entry.card = makeCard(entry);
                    cards.set(key, entry);
                    cardsAdded++;
                    placeCard(entry.card, found, index);
                    cardSizes.observe(entry.card, { box: 'border-box' });
                }
                let member = entry.members.find(item => item.path === key);
                if (member) member.pageY = pageY;
                if (!member) {
                    member = { path: key, source: new WeakRef(node), pageY, signature: read.signature };
                    entry.members.push(member);
                    postGroups.set(key, entry);
                    evicted.delete(key);
                    displayMember(entry, member, node, read);
                } else if (read) {
                    member.source = new WeakRef(node);
                    // X renders a post again (new elements) whenever it scrolls back into its page; the card is
                    // only copied again when what it shows changed.
                    if (read.signature !== member.signature) {
                        member.signature = read.signature;
                        displayMember(entry, member, node, read);
                    }
                }
                previous = { entry, down: links.down };
                dirtyCards.delete(node);
            }
        }
        // Cards copied in the other theme are recoloured to the reader's theme right away: X follows a switch a few
        // seconds later, and posts it no longer has on its page are never copied again.
        for (const copy of grid.querySelectorAll(`.x-reader-card-content[data-source-theme]:not([data-source-theme="${readerTheme}"])`)) {
            rethemeCopy(copy, readerTheme);
        }
        const nativeSurface = Array.from(document.querySelectorAll(
            '[role="dialog"], [role="alertdialog"], [role="menu"], [data-testid="Dropdown"]'
        )).some(element => !panel.contains(element) && element.getClientRects().length > 0 &&
            !(sidebarMenu && (element.contains(sidebarMenu) || sidebarMenu.contains(element))));
        const waitLeft = 10000 - (Date.now() - timelineStarted);
        const waitingForPosts = enabled && cards.size === 0 && waitLeft > 0;
        if (waitingForPosts && !waitingShown) {
            waitingShown = true;
            loadStatus.textContent = articles ? L('正在加载文章…', 'Loading articles…')
                : people ? L('正在加载用户…', 'Loading people…')
                : notifications ? L('正在加载通知…', 'Loading notifications…') : L('正在加载帖子…', 'Loading posts…');
            clearTimeout(waitingTimer);
            waitingTimer = setTimeout(scheduleSync, waitLeft + 50);
        } else if (!waitingForPosts && waitingShown) {
            waitingShown = false;
            if (!loading) loadStatus.textContent = '';
        }
        if (nativeMode && !webCardsPage(location.pathname)) evictCards();
        panel.hidden = !enabled || nativeSurface || (cards.size === 0 && !waitingForPosts);
        if (loading && (panel.hidden || !nearBottom())) finishLoading();
        if (!loading && !revealQueue.length && autoFillCount !== cardsAdded && nearBottom()) {
            autoFillCount = cardsAdded;
            loadWhenNearBottom();
        }
    }

    // Removes the oldest cards beyond maxNativeCards, skipping any whose post X still shows (it would be copied again
    // right away) or that is on screen in the app.
    function evictCards() {
        let over = cards.size - maxNativeCards;
        if (over <= 0) return;
        for (const card of Array.from(grid.children)) {
            if (over <= 0) break;
            const entry = cards.get(card.dataset.xReaderKey);
            if (!entry?.members?.length || entry.card !== card) continue;
            if (entry.members.some(member => nativeShown.has(member.path) || member.source.deref()?.isConnected)) continue;
            for (const member of entry.members) {
                postGroups.delete(member.path);
                if (member.pageY != null) evicted.set(member.path, member.pageY);
            }
            cards.delete(entry.key);
            cardSizes.unobserve(card);
            card.remove();
            over--;
        }
    }

    // Brings an evicted post back by moving X's page to where it was, then calls done with its new copy (or none
    // if X did not show it again in time).
    function restoreEvicted(path, done) {
        const started = Date.now();
        let jumped = 0;
        const look = () => {
            const copy = Array.from(grid.querySelectorAll('.x-reader-card-content[data-x-reader-path]'))
                .find(element => element.dataset.xReaderPath === path);
            if (copy || !evicted.has(path) || Date.now() - started > 6000) return done(copy);
            if (Date.now() - jumped > 1500) {
                jumped = Date.now();
                window.scrollTo({ top: Math.max(0, evicted.get(path) - window.innerHeight / 2), behavior: 'instant' });
            }
            scheduleSync();
            setTimeout(look, 100);
        };
        look();
    }

    // X was asked to delete an article: its card goes (fading) once X's row for it has gone, or stays if X kept it.
    function settleDeletedArticle() {
        const { path, at } = deletingArticle;
        const stillThere = Array.from(document.querySelectorAll('main [data-testid="cellInnerDiv"]'))
            .some(cell => readCell(cell, readArticle)?.path === path);
        if (stillThere) {
            if (Date.now() - at > 8000) deletingArticle = null;
            else setTimeout(scheduleSync, 300);
            return;
        }
        deletingArticle = null;
        const entry = cards.get(path);
        if (!entry) return;
        cards.delete(path);
        cardSizes.unobserve(entry.card);
        const card = entry.card;
        card.style.pointerEvents = 'none';
        const fade = matchMedia('(prefers-reduced-motion: reduce)').matches ? 0 : 200;
        card.animate([{ opacity: 1, transform: 'scale(1)' }, { opacity: 0, transform: 'scale(.96)' }],
            { duration: fade, easing: 'ease-in' }).finished.then(() => card.remove(), () => card.remove());
    }
    // The click on X's "Yes, delete" for the article whose menu the card opened.
    document.addEventListener('click', event => {
        if (!articleMenuFor || !event.target.closest?.('[data-testid="confirmationSheetConfirm"]')) return;
        if (!articlesPage(location.pathname)) return;
        deletingArticle = { path: articleMenuFor, at: Date.now() };
        articleMenuFor = null;
        setTimeout(scheduleSync, 300);
    }, true);

    // When X's page shows posts but none were found to copy, X has likely changed its page again: the app logs
    // what was there (at most once a minute), so the next change can be told from the log.
    let missedReported = 0;
    function reportMissedPosts(column, selector) {
        const shown = document.querySelectorAll('main article, main [role="article"]').length;
        if (!shown || Date.now() - missedReported < 60000) return;
        missedReported = Date.now();
        const testids = new Set(Array.from(document.querySelectorAll('main [data-testid]'), node => node.dataset.testid));
        bridge.send('reader:diagnostic', 'no posts copied on ' + location.pathname + ': ' + shown +
            ' articles in main, 0 matching ' + selector + ' in ' + (column?.dataset.testid || column?.tagName || 'nothing') +
            '; testids in main: ' + Array.from(testids).slice(0, 30).join(' '));
    }

    function scheduleSync() {
        if (scheduled) return;
        scheduled = true;
        requestAnimationFrame(() => {
            scheduled = false;
            sync();
            publishNativeSoon();
        });
    }

    // Native SwiftUI cards: the web cards stay in place (hidden) as the source of grouping, translation and
    // actions; their content is sent to the app, which draws the cards itself.
    let nativeMode = false;
    let nativeBottom = null;
    let lastPayload = '';
    let publishTimer;

    // Sends the cards at most once per interval, but always within it: waiting for the page to go quiet instead
    // held the first posts back for many seconds, because translations, pictures and new copies keep changing it
    // while X loads. Until the first screen is full every post is sent almost as soon as it is copied.
    function publishNativeSoon() {
        if (!nativeMode || publishTimer) return;
        const firstScreen = cards.size < 12;
        publishTimer = setTimeout(() => {
            publishTimer = undefined;
            publishNative();
        }, firstScreen ? 50 : 150);
    }

    // The app keeps every card it was sent, so only cards that are new or changed since the last message are
    // sent: the cards as last sent, by id, as their members' data (unchanged objects mean an unchanged card) and
    // as JSON (for members read again with the same content).
    let sentCards = new Map();
    // Numbers the messages, so the app can tell if it missed one and ask for everything again.
    let sentSeq = 0;

    function publishNative() {
        if (!nativeMode) return;
        const visible = !panel.hidden && !webCardsPage(location.pathname);
        // X's composer, menus and their dialogs are shown over the native cards by the transparent page.
        const overlay = document.documentElement.classList.contains('x-reader-composer-open');
        if (sentCards.session !== feedSession) {
            sentCards = new Map();
            sentCards.session = feedSession;
        }
        const posts = [];
        // Each card the app does not have yet says which card comes before it, so the app keeps X's order.
        let previousId = null;
        if (visible) {
            for (const card of grid.children) {
                if (!card.classList.contains('x-reader-card') || card.classList.contains('x-reader-notification')) continue;
                const members = Array.from(card.querySelectorAll(':scope > .x-reader-card-content[data-x-reader-path]'))
                    .map(cachedNativePost);
                const id = members[0]?.path;
                if (!id) continue;
                const after = previousId;
                previousId = id;
                const sent = sentCards.get(id);
                if (sent && sent.members.length === members.length && sent.members.every((member, index) => member === members[index])) {
                    continue;
                }
                const json = JSON.stringify(members);
                sentCards.set(id, { members, json });
                if (sent?.json !== json) posts.push({ id, members, after: after || '' });
            }
        }
        const shownProfile = visible && profile ? profile : null;
        const state = JSON.stringify({ visible, overlay, status: loadStatus.textContent || '', timeline: timelineKey || '',
            session: feedSession, profile: shownProfile?.signature || '' });
        if (!posts.length && state === lastPayload) return;
        lastPayload = state;
        bridge.send('reader:posts', JSON.stringify({ visible, overlay, status: loadStatus.textContent || '',
            timeline: timelineKey || '', session: feedSession, seq: ++sentSeq, posts, profile: shownProfile }));
    }

    bridge.on('reader:native-resync', () => {
        sentCards = new Map();
        lastPayload = '';
        publishNative();
    });

    // While the native cards cover the page, X's own videos are not seen, yet X plays the ones in its view (muted,
    // on its own). Each such video is paused as it starts: decoding it, and its time counting up under it, had the
    // page and the window drawn again every second while nothing on screen changed.
    function nativeCoversPage() {
        return nativeMode && !panel.hidden && !webCardsPage(location.pathname) &&
            !document.documentElement.classList.contains('x-reader-composer-open');
    }
    function pauseCoveredVideos() {
        if (!nativeCoversPage()) return;
        for (const video of document.querySelectorAll('video')) {
            if (!video.paused && !panel.contains(video)) video.pause();
        }
    }
    for (const type of ['play', 'playing']) {
        document.addEventListener(type, event => {
            if (event.target instanceof HTMLVideoElement) pauseCoveredVideos();
        }, true);
    }

    function setNativeMode(on) {
        nativeMode = Boolean(on);
        nativeBottom = null;
        lastPayload = '';
        // The app may have dropped what it had (e.g. native cards turned off and on): everything is sent again.
        sentCards = new Map();
        document.documentElement.classList.toggle('x-reader-native', nativeMode);
        pauseCoveredVideos();
        scheduleSync();
    }

    new MutationObserver(publishNativeSoon).observe(panel, { childList: true, subtree: true, characterData: true });
    document.addEventListener('xpostgrid:videos', event => {
        try {
            for (const [id, videos] of Object.entries(JSON.parse(event.detail))) postVideos.set(id, videos);
        } catch {
            return;
        }
        nativePosts = new WeakMap();
        publishNativeSoon();
    });
    document.addEventListener('xpostgrid:media', event => {
        try {
            const media = JSON.parse(event.detail);
            for (const [map, found] of [[postPhotos, media.photos], [postQuotes, media.quotes], [postLinks, media.links]]) {
                for (const [id, value] of Object.entries(found || {})) map.set(id, value);
                while (map.size > 5000) map.delete(map.keys().next().value);
            }
        } catch {
            return;
        }
        nativePosts = new WeakMap();
        publishNativeSoon();
    });
    // Counts change with nearly every response X sends, so only the copies of the posts whose count changed are
    // read again, not every card.
    document.addEventListener('xpostgrid:views', event => {
        const changed = new Set();
        try {
            for (const [id, count] of Object.entries(JSON.parse(event.detail))) {
                if (typeof count !== 'number' || postViews.get(id) === count) continue;
                postViews.set(id, count);
                changed.add(id);
            }
        } catch {
            return;
        }
        while (postViews.size > 5000) postViews.delete(postViews.keys().next().value);
        if (!changed.size) return;
        let stale = false;
        for (const copy of grid.querySelectorAll('.x-reader-card-content[data-x-reader-path]')) {
            if (!changed.has(copy.dataset.xReaderPath.split('/').pop()) || !nativePosts.has(copy)) continue;
            nativePosts.delete(copy);
            stale = true;
        }
        if (stale) publishNativeSoon();
    });
    document.addEventListener('xpostgrid:covers', event => {
        try {
            for (const [id, cover] of Object.entries(JSON.parse(event.detail))) {
                if (typeof cover?.url === 'string') articleCovers.set(id, cover);
            }
        } catch {
            return;
        }
        if (articleCovers.size > 5000) articleCovers.delete(articleCovers.keys().next().value);
        nativePosts = new WeakMap();
        publishNativeSoon();
    });
    // Followers and following of an account, from X's responses (see PageScripts.swift), passed on to the app with
    // the page they came on: the app keeps those of the signed-in account.
    document.addEventListener('xpostgrid:relations', event => {
        if (typeof event.detail === 'string' && event.detail.length < 4_000_000) {
            bridge.send('reader:relations', event.detail, location.pathname);
        }
    });
    // How the people in X's responses stand with the signed-in account (see PageScripts.swift), for the workbench's
    // tags.
    document.addEventListener('xpostgrid:ties', event => {
        if (typeof event.detail === 'string' && event.detail.length < 1_000_000) bridge.send('reader:ties', event.detail);
    });
    document.addEventListener('xpostgrid:replies', event => {
        if (typeof event.detail === 'string' && event.detail.length < 2_000_000) bridge.send('reader:replies', event.detail);
    });
    // X's player asking for one video segment over and over (see PageScripts.swift): reported for the app's log.
    document.addEventListener('xpostgrid:segment-loop', event => bridge.send('reader:segment-loop', event.detail));
    document.addEventListener('xpostgrid:avatars', event => {
        let added = false;
        try {
            for (const [handle, url] of Object.entries(JSON.parse(event.detail))) {
                if (typeof url !== 'string' || postAvatars.get(handle) === url) continue;
                postAvatars.set(handle, url);
                added = true;
            }
        } catch {
            return;
        }
        if (postAvatars.size > 5000) postAvatars.delete(postAvatars.keys().next().value);
        if (!added) return;
        nativePosts = new WeakMap();
        publishNativeSoon();
    });
    bridge.invoke('reader:native-mode').then(setNativeMode, () => {});
    bridge.on('reader:native-mode', (_event, on) => setNativeMode(on));
    bridge.on('reader:native-scroll', (_event, near) => {
        nativeBottom = Boolean(near);
        if (nativeBottom) loadWhenNearBottom();
        else if (loading) finishLoading();
    });
    // The app reports the cards on screen once scrolling settles. X's (hidden) page is moved to those posts, so X
    // has rendered them again by the time one of their buttons is used. Not near the end, where more posts load.
    bridge.on('reader:native-visible', (_event, paths) => {
        if (!Array.isArray(paths)) return;
        nativeShown = new Set(paths.filter(path => typeof path === 'string'));
        if (!nativeMode || loading || nativeBottom) return;
        const shown = new Set(Array.from(
            document.querySelectorAll('[data-testid="primaryColumn"] article[data-testid="tweet"]'), postPath));
        const places = [];
        let present = 0;
        for (const path of paths.slice(0, 60)) {
            if (typeof path !== 'string') continue;
            if (shown.has(path)) present++;
            const member = postGroups.get(path)?.members.find(item => item.path === path);
            const pageY = member ? member.pageY : evicted.get(path);
            if (pageY != null) places.push(pageY);
        }
        if (!places.length || present * 2 >= places.length) return;
        places.sort((a, b) => a - b);
        const middle = places[Math.floor(places.length / 2)];
        window.scrollTo({ top: Math.max(0, middle - window.innerHeight / 2), behavior: 'instant' });
        scheduleSync();
    });
    bridge.on('reader:native-action', (_event, ...args) => nativeAction(...args));
    function nativeAction(path, action, x, y, width, height, restored) {
        const copy = Array.from(grid.querySelectorAll('.x-reader-card-content[data-x-reader-path]'))
            .find(element => element.dataset.xReaderPath === path);
        if (!copy) {
            // A post whose web card was evicted: copied again once X shows it, then the button is used.
            if (!restored && evicted.has(path)) {
                // If X no longer shows it where it was, the post is opened instead, as a card does.
                restoreEvicted(path, found => found ? nativeAction(path, action, x, y, width, height, true)
                    : bridge.send('reader:open-post', path));
            }
            return;
        }
        if (action === 'translation') {
            const note = copy.querySelector('.x-reader-translated');
            if (note) toggleTranslation(note);
            return;
        }
        const control = copy.querySelector(`[data-x-reader-action="${CSS.escape(action)}"]`);
        if (!control) return;
        // Menus are placed next to the native button, whose frame (in page coordinates) the app sends along.
        nativeAnchor = Number.isFinite(x) ? {
            isConnected: true,
            getBoundingClientRect: () => new DOMRect(x, y, width, height)
        } : null;
        const bounds = control.getBoundingClientRect();
        control.dispatchEvent(new MouseEvent('click', {
            bubbles: true, cancelable: true,
            clientX: bounds.left + bounds.width / 2, clientY: bounds.top + bounds.height / 2
        }));
        nativeAnchor = null;
    }

    // Keep one screen of cards ready below the viewport; this also fills a screen that is not yet full.
    function nearBottom() {
        if (nativeMode && nativeBottom !== null) return nativeBottom;
        return panel.scrollHeight - panel.scrollTop - panel.clientHeight <= panel.clientHeight;
    }

    function finishLoading() {
        clearTimeout(loadTimer);
        if (loading) lastLoadEnded = Date.now();
        loading = false;
        loadStatus.textContent = '';
    }

    function advanceTimeline(stepsLeft) {
        if (panel.hidden || !nearBottom() || stepsLeft === 0) {
            finishLoading();
            return;
        }

        const before = window.scrollY;
        // X still fetches posts in response to scrolling its original timeline. X keeps the posts of about four
        // screens above its view on its page and the copies are made from those, so with the native cards (whose
        // columns take many posts a screen) the page moves on by more than a screen at a time. It moves at a
        // reader's pace, not as fast as X renders: about two screens a second at most.
        const step = nativeMode ? window.innerHeight * 1.5 : Math.max(window.innerHeight * 0.85, 400);
        window.scrollBy({ top: step, behavior: 'instant' });
        scheduleSync();
        if (window.scrollY === before) {
            // At the end of X's page: X's request for more adds to the page when it answers, which is looked for
            // every quarter second, up to two seconds.
            const height = document.scrollingElement.scrollHeight;
            const waitStarted = Date.now();
            const wait = () => {
                if (document.scrollingElement.scrollHeight > height + 2) {
                    advanceTimeline(stepsLeft - 1);
                } else if (Date.now() - waitStarted < 2000) {
                    loadTimer = setTimeout(wait, 250);
                } else if (window.scrollY < document.scrollingElement.scrollHeight - window.innerHeight - 2) {
                    advanceTimeline(stepsLeft - 1);
                } else {
                    finishLoading();
                }
            };
            loadTimer = setTimeout(wait, 250);
            return;
        }
        loadTimer = setTimeout(() => advanceTimeline(stepsLeft - 1), nativeMode ? 700 : 500);
    }

    function loadWhenNearBottom() {
        if (loading || revealQueue.length || panel.hidden || cards.size === 0 || !nearBottom()) return;
        const wait = lastLoadEnded + loadGap - Date.now();
        if (wait > 0) {
            // Tried again once the gap has passed, in case nothing else asks by then.
            if (!gapTimer) gapTimer = setTimeout(() => { gapTimer = undefined; loadWhenNearBottom(); }, wait);
            return;
        }
        loading = true;
        // X's page may have been following cards further up; X fetches more only at the end of its timeline. It goes
        // on from the last post copied, not straight to the end: X keeps only the posts near its view on its page,
        // and a jump past ones it had fetched but not yet shown left them out of the cards (up to a quarter of them).
        if (nativeMode) {
            window.scrollTo({ top: Math.max(window.scrollY, copiedBottom - window.innerHeight), behavior: 'instant' });
        }
        loadStatus.textContent = articlesPage(location.pathname) ? L('正在加载更多文章…', 'Loading more articles…')
            : peoplePage(location.pathname) ? L('正在加载更多用户…', 'Loading more people…')
            : location.pathname.startsWith('/notifications')
            ? L('正在加载更多通知…', 'Loading more notifications…') : L('正在加载更多帖子…', 'Loading more posts…');
        advanceTimeline(nativeMode ? 6 : 5);
    }

    panel.addEventListener('scroll', loadWhenNearBottom, { passive: true });
    window.addEventListener('resize', scheduleSync, { passive: true });
    panel.addEventListener('wheel', event => {
        if (event.deltaY > 0) loadWhenNearBottom();
    }, { passive: true });

    bridge.on('reader:topic-select', (_event, id) => {
        const control = toolbarControls.get(id);
        if (!control?.isConnected || control.getAttribute('aria-selected') === 'true') return;
        if (!id.startsWith('studio:')) {
            control.click();
            return;
        }
        if (nativeStudioClick) return;
        nativeStudioClick = true;
        control.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'instant' });
        requestAnimationFrame(() => {
            const bounds = control.getBoundingClientRect();
            const x = Math.floor((Math.max(0, bounds.left) + Math.min(innerWidth, bounds.right)) / 2);
            const y = Math.floor((Math.max(0, bounds.top) + Math.min(innerHeight, bounds.bottom)) / 2);
            if (control.contains(document.elementFromPoint(x, y))) {
                bridge.send('reader:studio-target', id, x, y);
            } else {
                control.click();
            }
            setTimeout(() => {
                nativeStudioClick = false;
                scheduleSync();
            }, 250);
        });
    });
    bridge.on('reader:native-nav', () => {
        const control = document.querySelector('[data-testid="AppTabBar_Profile_Link"]');
        if (control) control.click();
        else bridge.send('reader:native-nav-unavailable');
    });
    bridge.on('reader:more-select', (_event, label) => openMore(label));
    // The app's sidebar and buttons move within X's page, as X's own links do, rather than loading a page: X's page
    // loaded a second time in the app's web view stops on its start screen (with or without anything of the app's
    // in it), while moving within it is also quicker. The first of the paths that X's navigation links to is clicked;
    // a page it has no link for is reached through its router, which follows the history. Only a page where X is not
    // running is loaded.
    bridge.on('reader:nav-select', (_event, paths) => {
        const wanted = [].concat(paths).filter(path => typeof path === 'string' && path.startsWith('/') && !path.startsWith('//'));
        if (!wanted.length) return;
        const links = Array.from(document.querySelectorAll('header[role="banner"] nav a[href]'));
        for (const path of wanted) {
            const link = links.find(node => URL.parse(node.href)?.pathname === path);
            if (link) return link.click();
        }
        if (document.querySelector('header[role="banner"]')) return goInPage(wanted[0]);
        bridge.send('reader:nav-load', wanted[0]);
    });
    // The profile shown, read again on every sync and written only when it changed.
    function syncProfile(on) {
        const next = on ? readProfile() : null;
        if ((next?.signature || '') === (profile?.signature || '')) return;
        profile = next;
        profileHeader.hidden = !profile;
        if (profile) displayProfile(profileHeader, profile); else profileHeader.replaceChildren();
        publishNativeSoon();
    }

    // The profile card's controls are X's own: its button (edit, follow, unfollow, which X asks about first),
    // the lists of who it follows and who follows it, and its pictures.
    bridge.on('reader:profile-action', (_event, action) => {
        const target = profileControl(action);
        if (!target) return;
        if (action === 'button') {
            menuOpenedAt = Date.now();
            document.documentElement.classList.add('x-reader-composer-open');
        }
        target.click();
    });
    profileHeader.addEventListener('click', event => {
        const control = event.target.closest('[data-x-reader-profile-action]');
        if (!control) return;
        event.preventDefault();
        event.stopPropagation();
        const action = control.dataset.xReaderProfileAction;
        if (action === 'url') return bridge.send('reader:open-link', control.dataset.url);
        profileControl(action)?.click();
    });

    bridge.on('reader:compose', () => {
        const button = document.querySelector('[data-testid="SideNav_NewTweet_Button"]');
        if (button) button.click();
        else bridge.send('reader:nav-load', '/compose/post');
    });
    bridge.on('reader:translation-ready', () => retryTranslations(grid));
    // The reader's theme is kept on the root element instead of read from prefers-color-scheme: when the app's
    // appearance changes, X re-renders its whole page and the page cannot paint for a few seconds, so the app first
    // gives the reader the new theme through readerApplyTheme and only then lets X see the change.
    const scheme = matchMedia('(prefers-color-scheme: dark)');
    const setReaderTheme = theme => {
        readerTheme = theme;
        document.documentElement.dataset.readerTheme = theme;
    };
    setReaderTheme(scheme.matches ? 'dark' : 'light');
    scheme.addEventListener('change', () => {
        setReaderTheme(scheme.matches ? 'dark' : 'light');
        scheduleSync();
    });
    // Resolves once the cards have been painted in the new theme.
    globalThis.readerApplyTheme = theme => {
        setReaderTheme(theme === 'dark' ? 'dark' : 'light');
        sync();
        return new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    };
    new MutationObserver(scheduleSync).observe(document.documentElement, {
        attributes: true, attributeFilter: ['style', 'class']
    });
    bridge.on('reader:toggle-layout', () => {
        enabled = !enabled;
        sync();
    });
    new MutationObserver(records => {
        const sourceChanges = records.filter(record => !panel.contains(record.target));
        for (const { target } of sourceChanges) {
            const element = target instanceof Element ? target : target.parentElement;
            const sourceCard = element?.closest('[data-testid="notification"]') ||
                element?.closest('article[data-testid="tweet"]');
            if (sourceCard) dirtyCards.add(sourceCard);
        }
        if (sourceChanges.length) scheduleSync();
    }).observe(document.body, {
        childList: true,
        subtree: true,
        characterData: true,
        attributes: true,
        attributeFilter: ['aria-selected', 'aria-label', 'aria-expanded', 'data-testid', 'hidden', 'src', 'poster', 'style']
    });
    window.addEventListener('popstate', scheduleSync);
    sync();

    window.setTimeout(() => {
        const root = document.getElementById('react-root');
        const hasPageContent = document.querySelector('main, input, [role="dialog"]');
        const logoOnly = document.querySelector('svg') && document.body.innerText.trim().length < 12;
        if (!hasPageContent && (root?.childElementCount === 0 || logoOnly)) {
            bridge.send('reader:startup-stall');
        }
    }, 12000);
}

const studioTitle = /^(creator studio|创作者工作室|創作者工作室)$/i;

const studioGroups = [
    [L('节目', 'Programs'), [
        ['rewards', /^(原创内容奖励|原創內容獎勵|创作者收入分成|創作者收益分潤|original content rewards|creator revenue sharing|revenue sharing)$/i],
        ['subscriptions', /^(订阅|訂閱|创作者订阅|創作者訂閱|subscriptions|creator subscriptions)$/i]
    ]],
    [L('工具', 'Tools'), [
        ['live', /^(直播工作室|直播製作工具|live studio|live producer|media studio)$/i],
        ['analytics', /^(数据分析|數據分析|analytics)$/i],
        ['inspiration', /^(灵感|靈感|inspiration|inspirations)$/i],
        ['academy', /^(创作者学院|創作者學院|creator academy|creators academy)$/i]
    ]],
    [L('支持', 'Support'), [
        ['support', /^(联系支持|聯絡支援|contact support|get support)$/i],
        ['learn', /^(了解更多|進一步了解|瞭解更多|learn more)$/i]
    ]]
];

function studioTools(regions) {
    const headingSelector = 'h1, h2, h3, p, [role="heading"], [dir="auto"]';
    for (const region of new Set(regions.filter(Boolean))) {
        const headings = Array.from(region.querySelectorAll(headingSelector));
        const hasTitle = headings.some(heading => studioTitle.test(heading.textContent.trim()));
        const studioRoute = /\/(?:creator[-_]?studio|creator_hub|monetization|creators\/studio)(?:\/|$)/i.test(location.pathname);
        if (!hasTitle && !studioRoute) continue;

        const actionable = 'a[href], button, [role="link"], [role="button"], [tabindex="0"], [style*="cursor: pointer"]';
        const walker = document.createTreeWalker(region, NodeFilter.SHOW_TEXT);
        const entries = new Map();
        while (walker.nextNode()) {
            const title = walker.currentNode;
            const label = title.textContent.trim();
            if (!label || label.length > 80) continue;
            for (const [group, tools] of studioGroups) {
                for (const [id, pattern] of tools) {
                    if (entries.has(id) || !pattern.test(label)) continue;
                    const target = title.parentElement;
                    if (!target || target.closest('[role="menu"], [data-testid="Dropdown"], [data-testid="premium-hub-tab"]')) continue;
                    let control = target.closest(actionable);
                    if (!control) {
                        for (let parent = target.parentElement; parent && parent !== region; parent = parent.parentElement) {
                            if (getComputedStyle(parent).cursor !== 'pointer') continue;
                            if (parent.querySelector('svg') || parent.childElementCount > 1) {
                                control = parent;
                                break;
                            }
                        }
                    }
                    const row = control && region.contains(control) ? control : undefined;
                    const description = (row?.textContent || target.textContent).replace(/\s+/g, ' ').trim().slice(0, 240);
                    entries.set(id, { control: row || target, row, id: 'studio:' + id, label, group,
                        description, selected: false });
                }
            }
        }
        if (entries.size < 2) continue;
        return studioGroups.flatMap(([, tools]) => tools.map(([id]) => entries.get(id)).filter(Boolean));
    }
    return [];
}

function topicLabel(tab) {
    return tab?.innerText.trim() || tab?.getAttribute('aria-label')?.trim() || '';
}

function topicKey(tab) {
    return tab ? JSON.stringify([tab.getAttribute('href'), topicLabel(tab)]) : '';
}

// X's own colours in its light and dark themes, measured on its timeline, as pairs for each CSS property.
const xThemeColors = {
    color: [['rgb(15, 20, 25)', 'rgb(231, 233, 234)'], ['rgb(83, 100, 113)', 'rgb(113, 118, 123)']],
    backgroundColor: [['rgb(255, 255, 255)', 'rgb(0, 0, 0)'], ['rgb(207, 217, 222)', 'rgb(51, 54, 57)'],
        ['rgb(239, 243, 244)', 'rgb(32, 35, 39)']],
    borderColor: [['rgb(207, 217, 222)', 'rgb(47, 51, 54)'], ['rgb(239, 243, 244)', 'rgb(47, 51, 54)'],
        ['rgb(207, 217, 222)', 'rgb(51, 54, 57)']]
};

// Gives a card copied while X showed one theme the matching colours of the other, instead of the inverted fallback
// (which is only right until X's page and the reader agree again).
function rethemeCopy(copy, theme) {
    const toDark = theme === 'dark';
    const maps = Object.fromEntries(Object.entries(xThemeColors).map(([property, pairs]) =>
        [property, new Map(pairs.map(([light, dark]) => toDark ? [light, dark] : [dark, light]))]));
    for (const element of [copy, ...copy.querySelectorAll('*')]) {
        if (element.matches('img, video, svg *')) continue;
        const style = getComputedStyle(element);
        const color = maps.color.get(style.color);
        if (color) element.style.setProperty('color', color);
        const background = maps.backgroundColor.get(style.backgroundColor);
        if (background) element.style.setProperty('background-color', background);
        if (parseFloat(style.borderTopWidth) || parseFloat(style.borderBottomWidth) ||
            parseFloat(style.borderLeftWidth) || parseFloat(style.borderRightWidth)) {
            const border = maps.borderColor.get(style.borderTopColor) || maps.borderColor.get(style.borderBottomColor);
            if (border) element.style.setProperty('border-color', border);
        }
    }
    copy.dataset.sourceTheme = theme;
}

function pageTheme() {
    for (const element of [document.body, document.documentElement]) {
        const color = getComputedStyle(element).backgroundColor.match(/[\d.]+/g)?.map(Number);
        if (!color || (color.length === 4 && color[3] === 0)) continue;
        const [red, green, blue] = color;
        return red * 0.213 + green * 0.715 + blue * 0.072 < 128 ? 'dark' : 'light';
    }
    return 'light';
}

function positionCards(entries) {
    const grid = entries.find(({ target }) => target.isConnected)?.target.parentElement;
    if (!grid) return;
    const style = getComputedStyle(grid);
    const row = parseFloat(style.getPropertyValue('--x-reader-row'));
    const gap = parseFloat(style.getPropertyValue('--x-reader-gap'));
    if (!(row > 0) || !Number.isFinite(gap)) return;

    for (const { target, borderBoxSize } of entries) {
        const height = borderBoxSize[0]?.blockSize;
        if (target.parentElement === grid && height > 0) {
            target.style.setProperty('--x-reader-span', Math.ceil((height + gap) / row));
        }
    }
}

function postPath(article) {
    const valid = path => /^\/[A-Za-z0-9_]+\/status\/\d+$/.test(path || '');
    const permalink = article.querySelector('[data-testid="User-Name"] time, [data-testid="User-Name"] a[data-x-reader-time]')?.closest('a');
    const url = permalink && URL.parse(permalink.href);
    if (url?.origin === location.origin && valid(url.pathname)) return url.pathname;
    // X's newer layout keeps the post's address on the element around it (see x-layout.js).
    const wrapper = article.parentElement?.closest('[role="article"][data-href]');
    if (wrapper && valid(wrapper.dataset.href)) return wrapper.dataset.href;
    // Failing both, the post's first link to a post of its own, outside a quoted post.
    const own = Array.from(article.querySelectorAll('a[href*="/status/"]'))
        .map(link => !link.closest('[role="link"]') && URL.parse(link.href))
        .find(link => link?.origin === location.origin && valid(link.pathname));
    return own ? own.pathname : null;
}

// A post's text as X shows it: line breaks kept, emoji images as their characters, links inline.
function plainText(element) {
    if (!element) return '';
    let text = '';
    const walk = node => {
        if (node.nodeType === Node.TEXT_NODE) text += node.data;
        else if (node.nodeName === 'IMG') text += node.getAttribute('alt') || '';
        else if (node.nodeName === 'BR') text += '\n';
        else node.childNodes.forEach(walk);
    };
    walk(element);
    return text.trim();
}

// A post's text as runs of [text, link]: mentions, hashtags and URLs keep their destination.
function textRuns(element) {
    if (!element) return [];
    const runs = [];
    const add = (text, href = null) => {
        if (!text) return;
        const last = runs[runs.length - 1];
        if (last && last[1] === href) last[0] += text;
        else runs.push([text, href]);
    };
    const walk = (node, href) => {
        if (node.nodeType === Node.TEXT_NODE) add(node.data, href);
        else if (node.nodeName === 'IMG') add(node.getAttribute('alt') || '', href);
        else if (node.nodeName === 'BR') add('\n', href);
        else {
            const link = node.nodeName === 'A' && node.href ? node.href : href;
            node.childNodes.forEach(child => walk(child, link));
        }
    };
    walk(element, null);
    if (runs.length) {
        runs[0][0] = runs[0][0].replace(/^\s+/, '');
        runs[runs.length - 1][0] = runs[runs.length - 1][0].replace(/\s+$/, '');
    }
    return runs.filter(run => run[0]);
}

// Video files of posts by post id, collected from X's API responses by a script in X's page (native app only).
const postVideos = new Map();
// From X's API responses, there before X's page shows them: post id -> its photos [{ url, aspect }], the id of the
// post it quotes, its link preview's picture { url, aspect }.
const postPhotos = new Map();
const postQuotes = new Map();
const postLinks = new Map();
// Post id -> its X article's cover { url, aspect }, from X's API responses.
const articleCovers = new Map();
// Profile pictures by lowercased handle, from the same responses.
const postAvatars = new Map();
// Post id -> its view count, from X's API responses: X's timeline no longer shows it on the post.
const postViews = new Map();

// A count as X writes it: 8,322, 1.2万, 12万, 1.2亿 (or 12K, 1.2M).
function viewCount(n) {
    const short = (value, unit) => (value < 10 ? Math.floor(value * 10) / 10 : Math.floor(value)) + unit;
    if (n < 10000) return n.toLocaleString('en-US');
    if (uiChinese) return n < 1e8 ? short(n / 1e4, '万') : short(n / 1e8, '亿');
    return n < 1e6 ? short(n / 1e3, 'K') : n < 1e9 ? short(n / 1e6, 'M') : short(n / 1e9, 'B');
}

// A card's copy only changes when it is replaced (on a change of the post) or when a translation is shown or
// switched, so its data is kept until then instead of being read from the page for every card on each publish.
let nativePosts = new WeakMap();

function cachedNativePost(copy) {
    let post = nativePosts.get(copy);
    if (!post) {
        post = nativePost(copy);
        nativePosts.set(copy, post);
    }
    return post;
}

// One post of a card, as plain data for the native cards.
function nativePost(copy) {
    const names = Array.from(copy.querySelectorAll('[data-testid="User-Name"]'));
    const quoteRoot = names[1]?.closest('[role="link"]') || null;
    const own = selector => Array.from(copy.querySelectorAll(selector)).filter(element => !quoteRoot?.contains(element));
    const author = name => {
        if (!name) return null;
        const parts = name.innerText.split('\n').map(part => part.trim()).filter(part => part && part !== '·');
        return {
            name: parts[0] || '',
            handle: parts.find(part => part.startsWith('@')) || '',
            time: name.querySelector('time, [data-x-reader-time]')?.innerText.trim() || '',
            verified: Boolean(name.querySelector('[data-testid="icon-verified"]'))
        };
    };
    // The picture in the copy, or else the one X's API gave for the author (see postAvatars).
    // For the post itself only its own picture counts, not the quoted post's (which X may render first).
    const avatarSelector = '[data-testid="Tweet-User-Avatar"] img, [data-testid^="UserAvatar-Container"] img';
    const avatar = (image, person) => {
        const src = image?.src || postAvatars.get(person?.handle?.replace(/^@/, '').toLowerCase());
        return src ? src.replace('_normal.', '_bigger.') : null;
    };
    const photo = element => {
        const image = element.querySelector('img');
        const bounds = element.getBoundingClientRect();
        return image?.src ? { url: image.src, aspect: bounds.height > 0 ? bounds.width / bounds.height : 1.5 } : null;
    };
    const id = copy.dataset.xReaderPath.split('/').pop();
    // X's API's photos, when it gave them, rather than those on X's page, which come a moment after the post: the
    // card has its height from the first, and keeps it. A medium size, as on X's page.
    const apiPhotos = id => postPhotos.get(id)?.map(item => ({
        url: item.url.replace(/\.(jpe?g|png|webp)$/i, (_, ext) => `?format=${ext.toLowerCase() === 'jpeg' ? 'jpg' : ext.toLowerCase()}&name=medium`),
        aspect: item.aspect || 1.5
    }));
    const knownPhotos = apiPhotos(id);
    const knownLink = postLinks.get(id);
    const file = postVideos.get(id)?.[0];
    const main = own('[data-testid="tweetText"]')[0];
    const note = main?.nextElementSibling?.classList.contains('x-reader-translated') ? main.nextElementSibling.textContent : null;
    const video = own('[data-testid="videoPlayer"], [data-testid="videoComponent"]')[0];
    const poster = video?.querySelector('video')?.poster || video?.querySelector('img')?.src || file?.poster;
    const videoBounds = video?.getBoundingClientRect();
    // The same picture comes at different sizes (?name=small, &format=jpg), so it is compared without the query.
    const mediaKey = url => url.split('?')[0].replace(/\.(jpe?g|png|webp)$/i, '');
    const link = own('[data-testid="card.wrapper"]')[0];
    const linkImage = link?.querySelector('img')?.src;
    const linkBounds = link?.querySelector('img')?.closest('div[style], a')?.getBoundingClientRect();
    const controls = actionControls(copy);
    const actions = {};
    for (const [action, control] of Object.entries(controls)) {
        if (!control || action === 'more') continue;
        const testid = control.dataset.testid || '';
        actions[action] = {
            // X briefly keeps the old and the new number while a count changes.
            count: control.innerText.trim().split('\n')[0].trim(),
            active: ['unlike', 'unretweet', 'removeBookmark'].includes(testid)
        };
    }
    // X's timeline no longer shows a post's views on it: the count from its API, for the card's views button.
    if (!actions.analytics?.count && postViews.has(id)) {
        actions.analytics = { count: viewCount(postViews.get(id)), active: false };
    }
    let quote = null;
    if (quoteRoot) {
        const quotePhoto = quoteRoot.querySelector('[data-testid="tweetPhoto"]');
        // The quoted post's first photo, or its video's picture, from X's API when X's page has not shown it yet.
        const quoted = postQuotes.get(id);
        const quotedPoster = quoted && postVideos.get(quoted)?.[0]?.poster;
        const knownQuotePhoto = quoted && (apiPhotos(quoted)?.[0] ||
            (quotedPoster ? { url: quotedPoster, aspect: postVideos.get(quoted)[0].aspect || 16 / 9 } : null));
        quote = {
            author: author(names[1]),
            avatar: avatar(quoteRoot.querySelector(avatarSelector), author(names[1])),
            text: plainText(quoteRoot.querySelector('[data-testid="tweetText"]')),
            // X's API's first, the same shape before and after X's page shows it.
            photo: knownQuotePhoto || (quotePhoto ? photo(quotePhoto) : null)
        };
    }
    return {
        path: copy.dataset.xReaderPath,
        social: own('[data-testid="socialContext"]')[0]?.innerText.trim() || null,
        author: author(names[0]),
        avatar: avatar(own(avatarSelector)[0], author(names[0])),
        text: plainText(main),
        runs: textRuns(main),
        note,
        // Its text is in another language and its translation has not come yet (one that failed is not waited for).
        translating: Boolean(main && needsTranslation(main) && translationCache.get(main.textContent) !== false),
        showMore: own('[data-testid="tweet-text-show-more-link"]').length > 0,
        // X wraps a video in a tweetPhoto too, and may show its poster as a plain image: neither is a photo of its own.
        photos: knownPhotos || own('[data-testid="tweetPhoto"]')
            .filter(element => !element.closest('[data-testid="videoPlayer"], [data-testid="videoComponent"]')
                && !element.querySelector('[data-testid="videoPlayer"], [data-testid="videoComponent"], video'))
            .map(photo).filter(item => item && (!poster || mediaKey(item.url) !== mediaKey(poster))),
        video: poster ? (() => {
            return {
                url: poster,
                // X's API's shape first, the same before and after X's page shows the video.
                aspect: file?.aspect || (videoBounds?.height > 0 ? videoBounds.width / videoBounds.height : 16 / 9),
                // HLS starts quickly at a size that suits; GIFs only come as a small mp4.
                src: (file?.gif ? file?.mp4 : file?.hls || file?.mp4) || null,
                gif: Boolean(file?.gif)
            };
        })() : null,
        link: link ? {
            image: linkImage || knownLink?.url || null,
            aspect: knownLink?.aspect || (linkBounds?.height > 0 ? linkBounds.width / linkBounds.height : 1.91),
            title: link.innerText.split('\n').map(part => part.trim()).filter(Boolean).slice(0, 3).join('\n')
        } : articleTeaser(copy, id),
        quote,
        actions
    };
}

// An X article in a post (X marks it with an "Article" picture, and a cover when it has one): its cover, title and
// opening lines, for the native card's link preview. X's own label for it is kept.
const articleLabels = /^(文章|Article|Artículo|Artigo|記事|기사|Статья|Artikel)$/i;
function articleTeaser(copy, id) {
    const cover = copy.querySelector('[data-testid="article-cover-image"]');
    const mark = Array.from(copy.querySelectorAll('[aria-label]'))
        .find(node => articleLabels.test(node.getAttribute('aria-label').trim()));
    if (!mark && !cover) return null;
    // The article's block: the largest one around the mark that holds neither the author nor the buttons.
    let block = mark || cover;
    while (block.parentElement && block.parentElement !== copy &&
        !block.parentElement.querySelector('[data-testid="User-Name"], [data-testid="reply"]')) {
        block = block.parentElement;
    }
    const label = mark?.getAttribute('aria-label').trim() || L('文章', 'Article');
    const lines = block.innerText.split('\n').map(line => line.trim()).filter(line => line && line !== label);
    if (!lines.length) return null;
    // X's page shows the cover only once it is seen: the one from X's API is there before.
    const image = cover?.querySelector('img');
    const bounds = image?.getBoundingClientRect();
    const known = articleCovers.get(id);
    return {
        image: image?.src || known?.url || null,
        aspect: bounds?.height > 0 ? bounds.width / bounds.height : known?.aspect || 5 / 2,
        title: lines[0].slice(0, 200),
        label,
        excerpt: lines.slice(1).join(' ').slice(0, 400)
    };
}

// When a menu was last opened from a card; 0 when none is open.
let menuOpenedAt = 0;
let analyticsTranslation = 0;
let menuCheck = 0;
// When X's last question (delete this article?) went away: X opens its menu again when the question is cancelled
// by a click, as on its site, where the menu is beside its list. Here the list is hidden and the menu would float
// on its own, so the question is the end of it, as cancelling with Escape already is.
let alertOpen = false;
let alertClosedAt = 0;
// The article whose menu was opened last, and the one X was asked to delete (with when). Cards outlive X's rows,
// which X lets go of as its list scrolls, so a deleted article's card goes only once X has taken its row away.
let articleMenuFor = null;
let deletingArticle = null;
// While a native card's button is being forwarded: where its menu should appear.
let nativeAnchor = null;

// X anchors a post's menu to the original button, hidden under the cards, in page coordinates that move whenever
// X's page scrolls. Once it renders it is pinned next to the card's button instead (kept on screen), and held
// there while it stays open.
// X's menus and questions float over its page: in #layers, or in X's newer layout in a portal of their own.
function floating(role) {
    return document.querySelector(`#layers [role="${role}"], [data-base-ui-portal] [role="${role}"]`);
}

function placeMenu(cardControl, tries = 0) {
    const found = floating('menu');
    // In the newer layout the box placed is the portal's, which X moves the menu with.
    const menu = found?.closest('[data-base-ui-portal] > *') || found;
    if (!menu) {
        if (tries < 40) setTimeout(() => placeMenu(cardControl, tries + 1), 25);
        return;
    }
    const pin = () => {
        if (!menu.isConnected || !cardControl.isConnected) return false;
        const target = cardControl.getBoundingClientRect();
        const { width, height } = menu.getBoundingClientRect();
        let top = target.top;
        if (top + height > window.innerHeight - 8) top = target.bottom - height;
        top = Math.min(Math.max(8, top), Math.max(8, window.innerHeight - height - 8));
        const left = Math.min(Math.max(8, target.right - width), Math.max(8, window.innerWidth - width - 8));
        for (const [name, value] of [['position', 'fixed'], ['top', `${top}px`], ['left', `${left}px`],
            ['right', 'auto'], ['bottom', 'auto'], ['transform', 'none']]) {
            if (menu.style.getPropertyValue(name) !== value) menu.style.setProperty(name, value, 'important');
        }
        return true;
    };
    pin();
    const keep = () => { if (pin()) requestAnimationFrame(keep); };
    requestAnimationFrame(keep);
}

const menuActions = ['repost', 'share', 'more'];

const postActions = {
    reply: '[data-testid="reply"]',
    repost: '[data-testid="retweet"], [data-testid="unretweet"]',
    like: '[data-testid="like"], [data-testid="unlike"]',
    analytics: 'a[href$="/analytics"]',
    bookmark: '[data-testid="bookmark"], [data-testid="removeBookmark"]',
    share: '[data-testid="share"], [data-testid="shareButton"]'
};

function actionControls(article) {
    const group = Array.from(article.querySelectorAll('[role="group"], [data-x-reader-actions]')).find(element =>
        element.querySelector(postActions.reply) && element.querySelector(postActions.like)
    );
    if (!group) return {};

    const controls = Object.fromEntries(Object.entries(postActions).map(([action, selector]) => [
        action, group.querySelector(selector)
    ]));
    // The "…" menu sits in the post's header, outside the action bar; quoted posts have none.
    controls.more = Array.from(article.querySelectorAll('[data-testid="caret"]'))
        .find(button => button.closest('article') === article) || null;
    if (!controls.share) {
        const known = new Set(Object.values(controls));
        const menuButtons = Array.from(group.querySelectorAll('button[aria-haspopup="menu"]'))
            .filter(button => !known.has(button));
        if (menuButtons.length === 1) controls.share = menuButtons[0];
    }
    return controls;
}

// X draws a thread as a 2px line in the avatar column: below the avatar of a post continued by the next one,
// above the avatar of a post continuing the previous one (nested a few levels inside the column).
const threadLinkCache = new WeakMap();

function threadLinks(article) {
    const avatar = article.querySelector('[data-testid="Tweet-User-Avatar"]');
    if (!avatar) return {};
    let column = avatar;
    for (let level = 0; level < 3 && column.parentElement && column.parentElement !== article; level++) {
        column = column.parentElement;
    }
    // X draws the line to the next post once it has that post, which can be after this one was first read: the
    // answer is kept only while the avatar's column has the same elements.
    const elements = column.getElementsByTagName('div').length;
    const cached = threadLinkCache.get(article);
    if (cached?.elements === elements) return cached.links;
    const bounds = avatar.getBoundingClientRect();
    if (!bounds.width) return {};
    const center = (bounds.left + bounds.right) / 2;
    const links = {};
    for (const line of column.querySelectorAll('div')) {
        if (avatar.contains(line)) continue;
        const box = line.getBoundingClientRect();
        if (box.width < 1 || box.width > 3 || box.height < 4 || Math.abs((box.left + box.right) / 2 - center) > 3) continue;
        if (box.bottom <= bounds.top + 1) links.up = true;
        else if (box.top >= bounds.bottom - 1) links.down = true;
    }
    threadLinkCache.set(article, { elements, links });
    return links;
}

// A card holds one post, or every post of a conversation thread stacked in X's order.
function makeCard(entry) {
    const card = document.createElement('div');
    card.className = 'x-reader-card';
    card.dataset.xReaderKey = entry.key;
    card.tabIndex = 0;
    card.setAttribute('role', 'group');

    card.addEventListener('click', event => {
        event.preventDefault();
        event.stopPropagation();

        const translationNote = event.target.closest('.x-reader-translated');
        if (translationNote) {
            toggleTranslation(translationNote);
            return;
        }

        // Post copies ignore pointer events, so find the clicked post by position.
        const member = entry.members.find(item => {
            const bounds = item.copy?.getBoundingClientRect();
            return bounds && event.clientY >= bounds.top && event.clientY < bounds.bottom;
        }) || entry.members[0];
        if (!member) return;
        const path = member.path;
        const control = event.target.closest('[data-x-reader-action]');
        const anchor = nativeAnchor || control;
        const action = control?.dataset.xReaderAction;
        const openPost = () => bridge.send('reader:open-post', path);
        if (!action) return openPost();
        // X's reply composer opens in a sheet of the app's, in a page kept for it (see ReaderModel.replyPage), rather
        // than over the cards in this page, which had X route and render it while the cards were faded out.
        if (action === 'reply') return bridge.send('reader:reply', path);

        // X fills in a post's buttons in steps (the bookmark one comes a moment after the rest when it renders a
        // post again), so wait for this one before falling back to opening the post.
        const run = (source, waited = 0) => {
            // X may render the post once more while its buttons fill in: carry on with the new one.
            if (!source.isConnected) {
                source = Array.from(document.querySelectorAll('[data-testid="primaryColumn"] article[data-testid="tweet"]'))
                    .find(node => postPath(node) === path) || source;
            }
            if (!source.isConnected || postPath(source) !== path) return openPost();
            const original = actionControls(source)[action];
            if (!original?.isConnected || !source.contains(original)) {
                if (waited < 3000) setTimeout(() => run(source, waited + 50), 50);
                else openPost();
                return;
            }
            original.click();
            if (menuActions.includes(action)) {
                menuOpenedAt = Date.now();
                document.documentElement.classList.add('x-reader-composer-open');
                placeMenu(anchor);
            }
        };
        const source = member.source.deref();
        if (source?.isConnected && postPath(source) === path) return run(source);
        // X only keeps posts near its scroll position. The page follows the cards being read (see
        // reader:native-visible), so the post is usually still there; otherwise X's (hidden) page is put back where
        // the post was and the action waits for X to render it again, which can take a few seconds far up a long
        // timeline. X may still be laying out what comes before it, so the page is put back now and then.
        if (member.pageY == null) return openPost();
        const started = Date.now();
        let lastJump = 0;
        const find = () => {
            const article = Array.from(document.querySelectorAll('[data-testid="primaryColumn"] article[data-testid="tweet"]'))
                .find(node => postPath(node) === path);
            if (article) {
                member.source = new WeakRef(article);
                return run(article);
            }
            if (Date.now() - started > 8000) return openPost();
            if (Date.now() - lastJump > 1500) {
                window.scrollTo({ top: Math.max(0, member.pageY - window.innerHeight / 2), behavior: 'instant' });
                lastJump = Date.now();
            }
            setTimeout(find, 50);
        };
        find();
    }, true);
    card.addEventListener('keydown', event => {
        if (event.target === card && event.key === 'Enter' && entry.members[0]) {
            event.preventDefault();
            bridge.send('reader:open-post', entry.members[0].path);
        }
    });
    return card;
}

// An element for a card of the reader's own design.
function el(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text) node.textContent = text;
    return node;
}

// A card the reader makes itself (people, articles, notifications): focusable, and `activate` runs on a click or on
// Enter, with the event already kept from X's page.
function makeWebCard(className, role, activate) {
    const card = el('div', 'x-reader-card ' + className);
    card.tabIndex = 0;
    card.setAttribute('role', role);
    const run = event => {
        event.preventDefault();
        event.stopPropagation();
        activate(event);
    };
    card.addEventListener('click', run);
    card.addEventListener('keydown', event => {
        if (event.key === 'Enter' && event.target === card) run(event);
    });
    return card;
}

// Reading a cell is redone only when it changed: X calls for a sync on every change to its page, and reading (its
// text as laid out, its colours, what is visible) has the browser lay the page out. A cell's text and pictures stand
// for what is read from it.
const cellReads = new WeakMap();
function readCell(cell, read) {
    const fingerprint = cell.textContent + '\u0000' + Array.from(cell.querySelectorAll('img'), image => image.src).join();
    const cached = cellReads.get(cell);
    if (cached?.read === read && cached.fingerprint === fingerprint) return cached.value;
    const value = read(cell);
    cellReads.set(cell, { read, fingerprint, value });
    return value;
}

// The live cell X shows for `path`: the one a card was made from, or another X has rendered for it since.
function liveCell(path, source, read, selector) {
    const matches = cell => readCell(cell, read)?.path === path;
    if (source?.isConnected && matches(source)) return source;
    return Array.from(document.querySelectorAll(selector)).find(matches);
}

// A person in one of X's lists of people (X's UserCell), read for a card of the reader's own design.
function personText(element) {
    if (!element) return '';
    let text = '';
    const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
        if (node.nodeType === Node.TEXT_NODE) text += node.textContent;
        else if (node.tagName === 'IMG') text += node.alt || '';
        else if (node.tagName === 'BR') text += '\n';
    }
    return text.trim();
}

// X's button in a cell: follow, unfollow, cancel a request, or (among the creators) subscribe.
const personButtons = ['-follow', '-unfollow', '-cancel', '-subscribe'];
function personButton(cell) {
    return cell.querySelector(personButtons.map(end => `button[data-testid$="${end}"]`).join(', '));
}

function readPerson(cell) {
    const handle = cell.querySelector('[data-testid^="UserAvatar-Container-"]')?.dataset.testid.slice('UserAvatar-Container-'.length);
    if (!handle || !/^[A-Za-z0-9_]{1,15}$/.test(handle)) return null;
    const path = '/' + handle;
    const nameLink = Array.from(cell.querySelectorAll('a[href]')).find(link =>
        URL.parse(link.href)?.pathname === path && !link.querySelector('img') && !link.innerText.trim().startsWith('@'));
    const badge = cell.querySelector('svg[data-testid="icon-verified"]');
    const button = personButton(cell);
    // The bio is the visible text outside the name, handle and button (X keeps a hidden label for the button too).
    const bio = Array.from(cell.querySelectorAll('[dir="auto"]')).find(node => !node.closest('a, ' +
        personButtons.map(end => `[data-testid$="${end}"]`).join(', ')) && node.style.display !== 'none' && node.getClientRects().length);
    // X fills a cell in after adding it: it is read once its name and picture are there.
    const name = personText(nameLink);
    const avatar = cell.querySelector('[data-testid^="UserAvatar-Container-"] img')?.src;
    if (!name || !avatar) return null;
    const person = {
        path,
        handle,
        name,
        avatar,
        badge: badge ? getComputedStyle(badge).color : '',
        followsYou: cell.querySelector('[data-testid="userFollowIndicator"]')?.innerText.trim() || '',
        // Blank lines are dropped: the card shows three lines of bio.
        bio: personText(bio).replace(/\n\s*\n+/g, '\n').slice(0, 400),
        button: button ? { label: button.innerText.trim(), following: /-(?:unfollow|cancel)$/.test(button.dataset.testid) } : null
    };
    person.signature = JSON.stringify(person);
    return person;
}

// Goes to a page within X's page, as X's own links do (a full load stops on X's start screen).
function goInPage(path) {
    history.pushState(history.state, '', path);
    dispatchEvent(new PopStateEvent('popstate', { state: history.state }));
}

function personCell(path, source) {
    return liveCell(path, source, readPerson, '[data-testid="primaryColumn"] [data-testid="UserCell"]');
}

// The card opens the profile; its button is X's own (following, unfollowing, which X asks about first, subscribing).
function makePersonCard(path, sourceCell) {
    const card = makeWebCard('x-reader-person', 'link', event => {
        if (event.target.closest('.x-reader-person-translated')) return togglePersonTranslation(card);
        if (event.target.closest('.x-reader-person-follow')) return followFromCard(card, path, sourceCell());
        const cell = personCell(path, sourceCell());
        if (cell) cell.click(); else goInPage(path);
    });
    card.dataset.xReaderKey = path;
    return card;
}

// A card's button clicks X's own in the person's cell. X keeps only the cells near what it shows on its page: one
// it has let go is brought back by moving X's page to where it was, as for a post's buttons. Only if X does not
// show the cell again does the profile open, with its button.
// The button shows it is working at once, until X changes its own (the card is drawn anew from it) or in a few
// seconds gives up. Following needs no more; X asks before unfollowing or cancelling a request, and subscribing
// opens its own page, so for those its question shows over the cards.
function followFromCard(card, path, source) {
    const button = card.querySelector('.x-reader-person-follow');
    if (button?.dataset.pending) return;
    if (button) {
        button.dataset.pending = 'true';
        setTimeout(() => delete button.dataset.pending, 4000);
    }
    const started = Date.now();
    let lastJump = 0;
    const pageY = Number(card.dataset.pageY);
    const look = () => {
        const cell = personCell(path, source);
        const target = cell && personButton(cell);
        if (target) {
            if (!/-follow$/.test(target.dataset.testid)) {
                menuOpenedAt = Date.now();
                document.documentElement.classList.add('x-reader-composer-open');
            }
            return target.click();
        }
        if (!Number.isFinite(pageY) || Date.now() - started > 6000) {
            if (button) delete button.dataset.pending;
            return goInPage(path);
        }
        if (Date.now() - lastJump > 1500) {
            window.scrollTo({ top: Math.max(0, pageY - window.innerHeight / 2), behavior: 'instant' });
            lastJump = Date.now();
        }
        setTimeout(look, 50);
    };
    look();
}

function displayPerson(card, person) {
    const avatar = el('div', 'x-reader-person-avatar');
    if (person.avatar) {
        const image = el('img');
        image.src = person.avatar;
        image.alt = '';
        image.loading = 'lazy';
        avatar.append(image);
    }
    const name = el('div', 'x-reader-person-name');
    name.append(el('span', '', person.name));
    if (person.badge) {
        // X's check mark (its path, in its colour: blue, gold or grey).
        const badge = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
        badge.setAttribute('viewBox', '0 0 22 22');
        badge.setAttribute('class', 'x-reader-person-badge');
        badge.style.color = person.badge;
        badge.innerHTML = '<path fill="currentColor" d="M20.396 11c-.018-.646-.215-1.275-.57-1.816-.354-.54-.852-.972-1.438-1.246.223-.607.27-1.264.14-1.897-.131-.634-.437-1.218-.882-1.687-.47-.445-1.053-.75-1.687-.882-.633-.13-1.29-.083-1.897.14-.273-.587-.704-1.086-1.245-1.44S11.647 1.62 11 1.604c-.646.017-1.273.213-1.813.568s-.969.854-1.24 1.44c-.608-.223-1.267-.272-1.902-.14-.635.13-1.22.436-1.69.882-.445.47-.749 1.055-.878 1.688-.13.633-.08 1.29.144 1.896-.587.274-1.087.705-1.443 1.245-.356.54-.555 1.17-.574 1.817.02.647.218 1.276.574 1.817.356.54.856.972 1.443 1.245-.224.606-.274 1.263-.144 1.896.13.634.433 1.218.877 1.688.47.443 1.054.747 1.687.878.633.132 1.29.084 1.897-.136.274.586.705 1.084 1.246 1.439.54.354 1.17.551 1.816.569.647-.016 1.276-.213 1.817-.567s.972-.854 1.245-1.44c.604.239 1.266.296 1.903.164.636-.132 1.22-.447 1.68-.907.46-.46.776-1.044.908-1.681s.075-1.299-.165-1.903c.586-.274 1.084-.705 1.439-1.246.354-.54.551-1.17.569-1.816zM9.662 14.85l-3.429-3.428 1.293-1.302 2.072 2.072 4.4-4.794 1.347 1.246z"/>';
        name.append(badge);
    }
    const handle = el('div', 'x-reader-person-handle', '@' + person.handle);
    if (person.followsYou) handle.append(el('span', 'x-reader-person-follows-you', person.followsYou));
    const identity = el('div', 'x-reader-person-identity');
    identity.append(name, handle);
    const head = el('div', 'x-reader-person-head');
    head.append(avatar, identity);
    if (person.button) {
        const button = el('button', 'x-reader-person-follow', person.button.label);
        button.type = 'button';
        button.dataset.following = String(person.button.following);
        button.setAttribute('aria-label', person.button.label + ' @' + person.handle);
        head.append(button);
    }
    const parts = [head];
    if (person.bio) parts.push(el('div', 'x-reader-person-bio', person.bio));
    card.setAttribute('aria-label', L(`打开 ${person.name} 的主页`, `Open ${person.name}'s profile`));
    card.replaceChildren(...parts);
    translateCard(card);
}

// X's analytics are in English whatever the account's language; with the app in Chinese its labels are given in
// Chinese. Only text that is one of these labels exactly is changed (never one's posts, listed in the content
// tab), and X writing a label again (a new range, another tab) has it changed again.
const analyticsLabels = new Map(Object.entries({
    'Account overview': '账号概览', 'Video overview': '视频概览', 'Verified': '已认证', 'Verified only': '仅认证用户',
    'Impressions': '展示次数', 'Engagements': '互动次数', 'Engagement rate': '互动率', 'Engagement Rate': '互动率',
    'Profile visits': '主页访问', 'Profile clicks': '主页点击', 'Likes': '喜欢', 'Reposts': '转帖', 'Replies': '回复',
    'Quotes': '引用', 'Bookmarks': '书签', 'Shares': '分享', 'Posts': '帖子', 'Follows': '新增关注',
    'New follows': '新增关注', 'Unfollows': '取消关注', 'Follows over time': '关注变化',
    'Posts over time': '发帖变化', 'Followers': '关注者', 'Verified followers': '认证关注者',
    'Active followers': '活跃关注者', 'About active followers': '关于活跃关注者',
    'Active window: Last 24 hours': '活跃时段：过去 24 小时', 'Link clicks': '链接点击', 'URL clicks': '链接点击',
    'Detail expands': '展开详情', 'Media views': '媒体观看', 'Media engagements': '媒体互动',
    'Video views': '视频观看', 'Hashtag clicks': '话题标签点击', 'Permalink clicks': '帖子链接点击',
    'Select secondary metric': '选择对比指标', 'Select date range': '选择日期范围', 'Download CSV': '下载 CSV',
    'Daily': '按日', 'Weekly': '按周', 'Monthly': '按月', 'Bar': '柱状图', 'Line': '折线图', 'Area': '面积图',
    'Date': '日期', 'Published date': '发布日期', 'Sort by': '排序方式', 'Sort descending': '降序',
    'Sort ascending': '升序', 'Scroll to top': '回到顶部', 'Views': '观看次数', 'Watch Time (hours)': '观看时长（小时）',
    'Completion Rate': '完播率', 'Average Watch Time': '平均观看时长', 'Video Completion': '视频完播',
    'Start': '开始', 'Complete': '看完', 'Your videos': '你的视频', 'Video': '视频', 'Untitled': '无标题',
    'All': '全部', 'None': '无', 'No spaces available for the selected filter': '所选筛选条件下没有空间',
    'No data': '暂无数据', 'No data available': '暂无数据', 'Loading': '加载中', 'Top posts': '热门帖子',
    'Top locations': '主要地区', 'Gender': '性别', 'Age': '年龄', 'Country': '国家/地区', 'Language': '语言',
    'Follows over time info': '关于关注变化', 'Posts over time info': '关于发帖变化',
    'Active times': '活跃时段', 'Gender data may be inferred': '性别数据可能为推断', 'Male': '男性',
    'Female': '女性', 'Not specified': '未说明', 'Device': '设备', 'Web': '网页', 'Other': '其他',
    'Following': '关注关系', 'Non-followers': '非关注者', 'Least engaged': '互动最少', 'Most engaged': '互动最多',
    'Hong Kong SAR China': '中国香港', 'Macao SAR China': '中国澳门', 'Mo': '一', 'Tu': '二', 'We': '三', 'Th': '四', 'Fr': '五', 'Sa': '六', 'Su': '日'
}));
const analyticsPatterns = [
    [/^([\d,.]+[KMB万]?) views?$/, '$1 次观看'],
    [/^Last (\d+) days$/, '过去 $1 天'],
    [/^Last (\d+) hours$/, '过去 $1 小时']
];

// Countries and regions, by the English names X gives them (those of Intl.DisplayNames, as "Hong Kong SAR China").
try {
    const english = new Intl.DisplayNames(['en'], { type: 'region' });
    const chinese = new Intl.DisplayNames(['zh-Hans'], { type: 'region' });
    const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    for (const first of letters) {
        for (const second of letters) {
            const code = first + second;
            const name = english.of(code);
            const label = name && name !== code && chinese.of(code);
            if (label && label !== code && !analyticsLabels.has(name)) analyticsLabels.set(name, label);
        }
    }
} catch {}

function analyticsLabel(text) {
    const trimmed = text.trim();
    const label = analyticsLabels.get(trimmed);
    if (label) return text.replace(trimmed, label);
    for (const [pattern, replacement] of analyticsPatterns) {
        if (pattern.test(trimmed)) return text.replace(trimmed, trimmed.replace(pattern, replacement));
    }
    return null;
}

function translateAnalytics() {
    if (!uiChinese) return;
    for (const root of [document.querySelector('main'), document.getElementById('layers'),
        ...document.querySelectorAll('[data-base-ui-portal]')]) {
        if (!root) continue;
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
            if (node.parentElement?.closest('style, script, [contenteditable="true"]')) continue;
            const label = node.nodeValue.length < 80 && analyticsLabel(node.nodeValue);
            if (label && label !== node.nodeValue) node.nodeValue = label;
        }
        for (const element of root.querySelectorAll('[aria-label], [placeholder]')) {
            for (const name of ['aria-label', 'placeholder']) {
                const value = element.getAttribute(name);
                const label = value && value.length < 80 && analyticsLabel(value);
                if (label && label !== value) element.setAttribute(name, label);
            }
        }
    }
}

// One of one's own articles in X's list (a draft or a published one): its status and time, title and opening lines.
function readArticle(cell) {
    const link = cell.querySelector('a[href*="/compose/articles/edit/"]');
    const path = link && URL.parse(link.href)?.pathname;
    const title = cell.querySelector('[data-testid="twitter-article-title"]');
    if (!path || !title) return null;
    const titleText = personText(title);
    const lines = link.innerText.split('\n').map(line => line.trim()).filter(Boolean);
    const at = lines.indexOf(titleText.split('\n')[0]);
    const head = (at > 0 ? lines.slice(0, at) : lines.slice(0, 1)).filter(line => line !== '·');
    const article = {
        path,
        status: head[0] || '',
        published: /已发布|published/i.test(head[0] || ''),
        time: head.slice(1).join(' '),
        title: titleText || L('无标题', 'Untitled'),
        excerpt: (at >= 0 ? lines.slice(at + 1) : []).join(' ').slice(0, 400)
    };
    article.signature = JSON.stringify(article);
    return article;
}

// A draft opens in X's editor, within X's page (laid out for the app, see timeline.css, with back to the list); a
// published article in the app's detail window, as X's read-only preview. X's menu for it (focus mode, preview,
// delete) is opened by the card's button and placed by it.
function makeArticleCard(path, sourceCell) {
    const card = makeWebCard('x-reader-article', 'link', event => {
        const more = event.target.closest('.x-reader-article-more');
        if (!more && card.dataset.published !== 'true') {
            const link = liveCell(path, sourceCell(), readArticle, 'main [data-testid="cellInnerDiv"]')
                ?.querySelector('a[href*="/compose/articles/edit/"]');
            return link ? link.click() : goInPage(path);
        }
        if (!more) return bridge.send('reader:open-article', path.replace(/\/$/, '') + '/preview');
        const button = liveCell(path, sourceCell(), readArticle, 'main [data-testid="cellInnerDiv"]')
            ?.querySelector('button[aria-label]');
        if (!button) return;
        articleMenuFor = path;
        button.click();
        menuOpenedAt = Date.now();
        document.documentElement.classList.add('x-reader-composer-open');
        placeMenu(more);
    });
    card.dataset.xReaderKey = path;
    return card;
}

function displayArticle(card, article) {
    const meta = el('div', 'x-reader-article-meta');
    const status = el('span', 'x-reader-article-status', article.status);
    status.dataset.published = String(article.published);
    meta.append(status);
    if (article.time) meta.append(el('span', 'x-reader-article-time', article.time));
    const more = el('button', 'x-reader-article-more');
    more.type = 'button';
    more.setAttribute('aria-label', L('更多', 'More'));
    more.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="M3 12c0-1.1.9-2 2-2s2 .9 2 2-.9 2-2 2-2-.9-2-2zm9 2c1.1 0 2-.9 2-2s-.9-2-2-2-2 .9-2 2 .9 2 2 2zm7 0c1.1 0 2-.9 2-2s-.9-2-2-2-2 .9-2 2 .9 2 2 2z"/></svg>';
    meta.append(more);
    const parts = [meta, el('div', 'x-reader-article-title', article.title)];
    if (article.excerpt) parts.push(el('div', 'x-reader-article-excerpt', article.excerpt));
    card.dataset.published = String(article.published);
    card.setAttribute('aria-label', article.published ? L(`打开文章：${article.title}`, `Open article: ${article.title}`)
        : L(`编辑草稿：${article.title}`, `Edit draft: ${article.title}`));
    card.replaceChildren(...parts);
}

// The first card of the articles: a new article, with X's own button (X's editor then opens within the page).
// X makes a draft at once, so the card shows it is at work and takes no second click until X's editor is there
// (or, if X did nothing, for a few seconds): a click more would make another, empty draft.
function makeNewArticleCard() {
    const label = L('撰写新文章', 'Write a new article');
    const card = makeWebCard('x-reader-article x-reader-article-new', 'button', () => {
        if (card.dataset.pending) return;
        const button = document.querySelector('main [aria-label="create"], main [data-testid="empty_state_button_text"]');
        const target = button?.closest('button, [role="button"], a') || button;
        if (!target) return;
        card.dataset.pending = 'true';
        card.setAttribute('aria-busy', 'true');
        labelElement.textContent = L('正在创建…', 'Creating…');
        const started = Date.now();
        const settle = () => {
            if (articlesPage(location.pathname) && Date.now() - started < 8000) return setTimeout(settle, 200);
            delete card.dataset.pending;
            card.removeAttribute('aria-busy');
            labelElement.textContent = label;
        };
        target.click();
        setTimeout(settle, 200);
    });
    card.setAttribute('aria-label', label);
    const labelElement = el('div', 'x-reader-article-new-label', label);
    card.append(el('div', 'x-reader-article-plus', '+'), labelElement);
    return card;
}

// The profile on X's page: its pictures, name and handle, bio, details, counts and X's button, read for the
// reader's own profile card. None until X has its name there.
function profileColumnControls(column) {
    return Array.from(column.querySelectorAll('a[href], button')).filter(node =>
        !node.closest('[data-testid="cellInnerDiv"], [data-testid="UserCell"], article, [role="tablist"]'));
}

function profileLink(column, handle, end) {
    const path = ('/' + handle + end).toLowerCase();
    return profileColumnControls(column).find(node => node.matches('a[href]') &&
        URL.parse(node.href)?.pathname.toLowerCase() === path);
}

function profileButton(column) {
    return profileColumnControls(column).find(node => node.matches('[data-testid="editProfileButton"], ' +
        '[data-testid$="-follow"], [data-testid$="-unfollow"], [data-testid$="-cancel"]'));
}

function profileControl(action) {
    const column = document.querySelector('[data-testid="primaryColumn"]');
    const handle = location.pathname.split('/')[1];
    if (!column || !handle) return null;
    if (action === 'button') return profileButton(column);
    const ends = { following: '/following', followers: '/verified_followers', known: '/followers_you_follow',
        avatar: '/photo', banner: '/header_photo' };
    if (!ends[action]) return null;
    return profileLink(column, handle, ends[action]) ||
        (action === 'followers' ? profileLink(column, handle, '/followers') : null);
}

function readProfile() {
    const column = document.querySelector('[data-testid="primaryColumn"]');
    const nameBox = column?.querySelector('[data-testid="UserName"]');
    const handle = location.pathname.split('/')[1];
    if (!nameBox || !handle) return null;
    const nameText = personText(nameBox);
    const at = nameText.toLowerCase().lastIndexOf('@' + handle.toLowerCase());
    const name = (at > 0 ? nameText.slice(0, at) : nameText).replace(/\s+/g, ' ').trim();
    if (!name) return null;
    const count = link => {
        if (!link) return null;
        const text = link.innerText.replace(/\s+/g, ' ').trim();
        const match = /^([\d.,]+\s*[万亿KMBkmb]?)\s*(.*)$/.exec(text);
        return match ? { value: match[1].trim(), label: match[2] } : { value: '', label: text };
    };
    const kinds = { UserProfessionalCategory: 'category', UserLocation: 'location', UserUrl: 'url',
        UserBirthdate: 'birthday', UserJoinDate: 'joined' };
    const items = Array.from(column.querySelector('[data-testid="UserProfileHeader_Items"]')?.children || [])
        .map(item => {
            const link = item.matches('a[href]') ? item : item.querySelector('a[href]');
            const about = link && /\/about$/.test(URL.parse(link.href)?.pathname || '');
            const kind = kinds[item.dataset.testid] || (about ? 'joined' : 'other');
            return { kind, text: item.innerText.replace(/\s+/g, ' ').trim(),
                url: kind === 'url' && link ? link.href : '' };
        })
        .filter(item => item.text).slice(0, 6);
    const button = profileButton(column);
    const buttonKind = !button ? '' : button.dataset.testid === 'editProfileButton' ? 'edit'
        : /-unfollow$/.test(button.dataset.testid) ? 'following' : /-cancel$/.test(button.dataset.testid) ? 'pending' : 'follow';
    const badge = nameBox.querySelector('svg[data-testid="icon-verified"]');
    const heading = column.querySelector('h2[role="heading"]')?.parentElement?.innerText.split('\n').map(line => line.trim());
    const result = {
        handle,
        name,
        badge: badge ? getComputedStyle(badge).color : '',
        avatar: profileLink(column, handle, '/photo')?.querySelector('img')?.src || '',
        banner: profileLink(column, handle, '/header_photo')?.querySelector('img')?.src || '',
        bio: personText(column.querySelector('[data-testid="UserDescription"]')).slice(0, 600),
        items,
        posts: heading?.length > 1 ? heading[heading.length - 1].slice(0, 40) : '',
        following: count(profileLink(column, handle, '/following')),
        followers: count(profileLink(column, handle, '/verified_followers') || profileLink(column, handle, '/followers')),
        known: profileLink(column, handle, '/followers_you_follow')?.innerText.replace(/\s+/g, ' ').trim().slice(0, 160) || '',
        followsYou: nameBox.querySelector('[data-testid="userFollowIndicator"]')?.innerText.trim() || '',
        button: button ? { kind: buttonKind, label: button.innerText.trim().slice(0, 40) } : null
    };
    result.signature = JSON.stringify(result);
    return result;
}

const profileItemIcons = {
    category: 'M7 3h10v3h4v14H3V6h4V3zm2 3h6V5H9v1zM5 8v10h14V8H5z',
    location: 'M12 2a7 7 0 0 1 7 7c0 5-7 13-7 13S5 14 5 9a7 7 0 0 1 7-7zm0 4.5A2.5 2.5 0 1 0 12 11.5 2.5 2.5 0 0 0 12 6.5z',
    url: 'M10.6 13.4a1 1 0 0 1 0-1.4l3.5-3.5a1 1 0 1 1 1.4 1.4L12 13.4a1 1 0 0 1-1.4 0zM8.5 16.9l-1.4-1.4 3-3-1.4-1.4-3 3a3 3 0 0 0 4.2 4.2l3-3-1.4-1.4-3 3zm7-9.8 1.4 1.4-3 3 1.4 1.4 3-3a3 3 0 0 0-4.2-4.2l-3 3 1.4 1.4 3-3z',
    birthday: 'M12 3c1 1.2 1.5 2.2 1.5 3a1.5 1.5 0 0 1-3 0c0-.8.5-1.8 1.5-3zM5 10h14v4H5zm1 5h12v6H6z',
    joined: 'M7 2h2v2h6V2h2v2h3v17H4V4h3V2zm-1 7v10h12V9H6z',
    other: 'M12 4a8 8 0 1 0 0 16 8 8 0 0 0 0-16z'
};

// The web profile card: the banner, the picture over its edge, X's button, name and handle, bio, details and counts.
function displayProfile(header, profile) {
    const banner = el('div', 'x-reader-profile-banner');
    banner.dataset.xReaderProfileAction = 'banner';
    if (profile.banner) {
        const image = el('img');
        image.src = profile.banner;
        image.alt = '';
        banner.append(image);
    }
    const avatar = el('div', 'x-reader-profile-avatar');
    avatar.dataset.xReaderProfileAction = 'avatar';
    if (profile.avatar) {
        const image = el('img');
        image.src = profile.avatar;
        image.alt = '';
        avatar.append(image);
    }
    const name = el('div', 'x-reader-profile-name');
    name.append(el('span', '', profile.name));
    if (profile.badge) {
        const badge = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
        badge.setAttribute('viewBox', '0 0 22 22');
        badge.setAttribute('class', 'x-reader-person-badge');
        badge.style.color = profile.badge;
        badge.innerHTML = '<path fill="currentColor" d="M20.396 11c-.018-.646-.215-1.275-.57-1.816-.354-.54-.852-.972-1.438-1.246.223-.607.27-1.264.14-1.897-.131-.634-.437-1.218-.882-1.687-.47-.445-1.053-.75-1.687-.882-.633-.13-1.29-.083-1.897.14-.273-.587-.704-1.086-1.245-1.44S11.647 1.62 11 1.604c-.646.017-1.273.213-1.813.568s-.969.854-1.24 1.44c-.608-.223-1.267-.272-1.902-.14-.635.13-1.22.436-1.69.882-.445.47-.749 1.055-.878 1.688-.13.633-.08 1.29.144 1.896-.587.274-1.087.705-1.443 1.245-.356.54-.555 1.17-.574 1.817.02.647.218 1.276.574 1.817.356.54.856.972 1.443 1.245-.224.606-.274 1.263-.144 1.896.13.634.433 1.218.877 1.688.47.443 1.054.747 1.687.878.633.132 1.29.084 1.897-.136.274.586.705 1.084 1.246 1.439.54.354 1.17.551 1.816.569.647-.016 1.276-.213 1.817-.567s.972-.854 1.245-1.44c.604.239 1.266.296 1.903.164.636-.132 1.22-.447 1.68-.907.46-.46.776-1.044.908-1.681s.075-1.299-.165-1.903c.586-.274 1.084-.705 1.439-1.246.354-.54.551-1.17.569-1.816zM9.662 14.85l-3.429-3.428 1.293-1.302 2.072 2.072 4.4-4.794 1.347 1.246z"/>';
        name.append(badge);
    }
    const handle = el('div', 'x-reader-profile-handle', '@' + profile.handle);
    if (profile.followsYou) handle.append(el('span', 'x-reader-person-follows-you', profile.followsYou));
    if (profile.posts) handle.append(el('span', 'x-reader-profile-posts', profile.posts));
    // Who it is, and the facts about it: side by side under the banner on a wide card (see timeline.css).
    const identity = el('div', 'x-reader-profile-identity');
    identity.append(name, handle);
    if (profile.bio) identity.append(el('div', 'x-reader-profile-bio', profile.bio));
    const facts = el('div', 'x-reader-profile-facts');
    const parts = [];
    if (profile.items.length) {
        const items = el('div', 'x-reader-profile-items');
        for (const item of profile.items) {
            const node = el(item.url ? 'a' : 'span', 'x-reader-profile-item');
            const icon = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
            icon.setAttribute('viewBox', '0 0 24 24');
            icon.innerHTML = `<path fill="currentColor" d="${profileItemIcons[item.kind] || profileItemIcons.other}"/>`;
            node.append(icon, el('span', '', item.text));
            if (item.url) {
                node.href = item.url;
                node.dataset.xReaderProfileAction = 'url';
                node.dataset.url = item.url;
            }
            items.append(node);
        }
        parts.push(items);
    }
    const counts = el('div', 'x-reader-profile-counts');
    for (const [key, value] of [['following', profile.following], ['followers', profile.followers]]) {
        if (!value) continue;
        const link = el('button', 'x-reader-profile-count');
        link.type = 'button';
        link.dataset.xReaderProfileAction = key;
        link.append(el('b', '', value.value), el('span', '', value.label));
        counts.append(link);
    }
    if (counts.childElementCount) parts.push(counts);
    if (profile.known) {
        const known = el('button', 'x-reader-profile-known', profile.known);
        known.type = 'button';
        known.dataset.xReaderProfileAction = 'known';
        parts.push(known);
    }
    facts.append(...parts);
    const main = el('div', 'x-reader-profile-main');
    main.append(avatar, identity, facts);
    if (profile.button) {
        const button = el('button', 'x-reader-profile-button', profile.button.label);
        button.type = 'button';
        button.dataset.kind = profile.button.kind;
        button.dataset.xReaderProfileAction = 'button';
        main.append(button);
    }
    header.replaceChildren(banner, main);
}

function notificationLink(node) {
    // X's newer layout keeps where a notification leads on the link element around it (see x-layout.js).
    const wrapper = node.parentElement?.closest('[role="link"][data-href]');
    const target = wrapper && URL.parse(wrapper.dataset.href, location.origin);
    if (target && xOrigins.includes(target.origin)) return target.href;
    const direct = node.closest('a[href]');
    const anchors = direct ? [direct] : Array.from(node.querySelectorAll('a[href]'));
    const urls = [...new Set(anchors.map(anchor => URL.parse(anchor.href))
        .filter(url => xOrigins.includes(url?.origin) && !url.username && !url.password)
        .map(url => url.href))];
    return urls.find(href => /^\/[A-Za-z0-9_]+\/status\/\d+\/?$/.test(new URL(href).pathname)) ||
        (urls.length === 1 ? urls[0] : undefined);
}

// A notification's time in milliseconds (its latest activity, which X orders them by), or '' if it shows none.
function notificationTime(node) {
    return Date.parse(node.querySelector('time[datetime]')?.dateTime) || '';
}

// Where an item sits in X's list: its cell's translateY (no layout needed), or failing that its place on the page.
function listPosition(node) {
    const cell = node.closest('[data-testid="cellInnerDiv"]');
    const y = /translateY\((-?[\d.]+)px\)/.exec(cell?.style.transform || '');
    return y ? Number(y[1]) : node.getBoundingClientRect().top + window.scrollY;
}

// A notification's key leaves out the time as shown ("6 h"), which changes as it ages: its exact time stands for it.
function notificationKey(node) {
    const time = node.querySelector('time[datetime], [data-x-reader-time]');
    let text = node.innerText;
    if (time?.innerText) text = text.replace(time.innerText, '');
    text = text.replace(/\s+/g, ' ').trim();
    if (!text && !notificationLink(node)) return null;
    return JSON.stringify([text, notificationLink(node), time?.dateTime]);
}

function makeNotificationCard(node, key, sourceNotification, showOriginal, read) {
    const destination = notificationLink(node);
    const card = makeWebCard('x-reader-notification', 'link', () => {
        const source = sourceNotification();
        if (source?.isConnected && notificationKey(source) === card.dataset.xReaderKey) {
            const target = source.closest('a[href], [role="link"], [role="button"]') || source;
            target.click();
            return;
        }
        if (!destination) return showOriginal();
        const url = new URL(destination);
        if (/^\/[A-Za-z0-9_]+\/status\/\d+\/?$/.test(url.pathname)) {
            bridge.send('reader:open-post', url.pathname.replace(/\/$/, ''));
        } else {
            bridge.send('reader:open-notification', url.pathname + url.search + url.hash);
        }
    });
    card.dataset.xReaderKey = key;
    card.dataset.xReaderTime = notificationTime(node);
    displayNotification(card, node, read);
    return card;
}

function displayNotification(card, node, read) {
    const copy = copyCardContent(node, read);
    copy.inert = true;
    card.setAttribute('aria-label', read.label || L('打开通知', 'Open notification'));
    card.replaceChildren(copy);
}

// What copying a post or notification needs to read from X's page, read in one go before any card is written.
// The signature covers what a card shows (text and counts, pictures, button states, theme), so a post X merely
// rendered again is not copied again.
/// The post's text without what X shows over its videos (the time counting up while one plays), which changes every
/// second and would have the card copied again each time.
function textWithoutVideoTimes(node) {
    let text = node.textContent;
    for (const video of node.querySelectorAll('[data-testid="videoComponent"]')) text = text.replace(video.textContent, '');
    return text;
}

function readSource(node, theme, notification) {
    const states = Array.from(node.querySelectorAll(
        '[data-testid="like"], [data-testid="unlike"], [data-testid="retweet"], [data-testid="unretweet"], ' +
        '[data-testid="bookmark"], [data-testid="removeBookmark"]'), control => control.dataset.testid);
    const media = Array.from(node.querySelectorAll('img, video, [style*="background-image"]'), element =>
        element.getAttribute('src') || element.getAttribute('poster') || element.style.backgroundImage || '');
    return {
        theme,
        color: getComputedStyle(node).color,
        label: notification ? node.innerText.trim().slice(0, 160)
            : node.querySelector('[data-testid="User-Name"]')?.innerText.split('\n')[0]?.trim() || '',
        signature: [theme, textWithoutVideoTimes(node), states.join(), media.join()].join('\u0000')
    };
}

// Marks a reply's "Replying to @…" line, which the notifications keep on one line (see timeline.css).
function markReplyTo(copy) {
    const text = copy.querySelector('[data-testid="tweetText"]');
    // textContent, not innerText: the copy is not on the page yet, and WebKit lays out the whole page for each
    // innerText first, which with the cards and X's long page took most of a second per post while loading.
    const mention = text && Array.from(copy.querySelectorAll('a[href]')).find(link => link.textContent.trim().startsWith('@') &&
        !link.closest('[data-testid="User-Name"], [data-testid="tweetText"], [role="group"]'));
    let line = mention;
    while (line?.parentElement && !line.parentElement.contains(text)) line = line.parentElement;
    if (line && line !== mention && !line.contains(text)) line.setAttribute('data-x-reader-reply-to', '');
}

function displayMember(entry, member, article, read) {
    const copy = copyCardContent(article, read);
    copy.dataset.xReaderPath = member.path;
    markReplyTo(copy);
    for (const [action, control] of Object.entries(actionControls(copy))) {
        if (!control) continue;
        control.dataset.xReaderAction = action;
        control.tabIndex = 0;
    }
    if (member.copy?.parentElement === entry.card) member.copy.replaceWith(copy);
    else entry.card.append(copy);
    member.copy = copy;
    if (member === entry.members[0]) {
        const author = read.label;
        const label = author ? L(`打开 ${author} 的原帖`, `Open ${author}'s post`) : L('打开原帖', 'Open post');
        entry.card.setAttribute('aria-label', entry.members.length > 1 ? label + threadSuffix : label);
    } else {
        const label = entry.card.getAttribute('aria-label') || L('打开原帖', 'Open post');
        entry.card.setAttribute('aria-label', (label.endsWith(threadSuffix) ? label.slice(0, -threadSuffix.length) : label) + threadSuffix);
    }
    translateCard(entry.card);
}

// Post text in another language than the system's (globalThis.readerTranslationTarget, set by the app) is shown
// translated, by Apple's on-device translation or Google. The note under it switches between translation and
// original. X's page is untouched.
const translationCache = new Map(); // original text -> { text, provider } | null while pending | false for none
const translationQueue = [];
const translationAttempts = new Map();
const showingOriginal = new Set(); // original texts the reader switched back to
const translatedElements = new WeakMap(); // post text element -> { original, nodes, result, language }
const languageNames = new Intl.DisplayNames([uiChinese ? 'zh-Hans' : 'en'], { type: 'language' });
const translationTarget = String(globalThis.readerTranslationTarget || 'zh-Hans');
const targetBase = translationTarget.split('-')[0].toLowerCase();

// X's language tag as a name in the UI language, e.g. "en" -> "英语" or "English"; "in" and "iw" are X's legacy tags.
function languageName(tag) {
    const code = ({ in: 'id', iw: 'he' })[tag?.toLowerCase()] || tag;
    try {
        return code ? languageNames.of(code) : '';
    } catch {
        return '';
    }
}
let activeTranslations = 0;
// Back-off per language, so one language failing (e.g. Google rate limiting) does not hold up the others.
const translationPausedUntil = new Map();

// X's language tag for a post's text. X sometimes tags Chinese as Japanese or Korean: Han characters without kana
// or Hangul are taken as Chinese.
function postLanguage(element) {
    const lang = (element.getAttribute('lang') || '').toLowerCase();
    const text = element.textContent;
    if (/^(ja|ko)/.test(lang) && /\p{Script=Han}/u.test(text) &&
        !/[\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]/u.test(text)) return 'zh';
    return lang;
}

function needsTranslation(element) {
    const lang = postLanguage(element);
    if (!lang || /^(und|zxx|art|q)/.test(lang) || translatedElements.has(element) || !element.textContent.trim()) return false;
    return lang.split('-')[0] !== targetBase;
}

function showTranslation(element, original, result) {
    if (translatedElements.has(element)) return;
    // Keep the original nodes so links, mentions and emoji come back when switching to the original.
    translatedElements.set(element, { original, result, language: languageName(postLanguage(element)),
        nodes: [...element.childNodes].map(node => node.cloneNode(true)) });
    const note = document.createElement('div');
    note.className = 'x-reader-translated';
    note.setAttribute('role', 'button');
    element.after(note);
    renderTranslation(element);
}

function renderTranslation(element) {
    const copy = element.closest('.x-reader-card-content');
    if (copy) nativePosts.delete(copy);
    const state = translatedElements.get(element);
    const note = element.nextElementSibling;
    if (!state || !note?.classList.contains('x-reader-translated')) return;
    const showOriginal = showingOriginal.has(state.original);
    if (showOriginal) element.replaceChildren(...state.nodes.map(node => node.cloneNode(true)));
    else element.textContent = state.result.text;
    const source = uiChinese
        ? `由 ${state.result.provider} 翻译${state.language ? `（${state.language}）` : ''}`
        : `Translated from ${state.language || 'another language'} by ${state.result.provider}`;
    const showTranslated = L('显示译文', 'Show translation');
    const showOriginalText = L('显示原文', 'Show original');
    note.textContent = showOriginal ? `${showTranslated} · ${source}` : `${source} · ${showOriginalText}`;
    note.title = showOriginal ? showTranslated : showOriginalText;
}

function toggleTranslation(note) {
    const element = note.previousElementSibling;
    const state = element && translatedElements.get(element);
    if (!state) return;
    if (showingOriginal.has(state.original)) showingOriginal.delete(state.original);
    else showingOriginal.add(state.original);
    renderTranslation(element);
}

function translateCard(card) {
    if (card.classList.contains('x-reader-person')) return translatePerson(card);
    for (const element of card.querySelectorAll('[data-testid="tweetText"]')) {
        if (!needsTranslation(element)) continue;
        const original = element.textContent;
        const cached = translationCache.get(original);
        if (cached) {
            showTranslation(element, original, cached);
        } else if (cached === undefined) {
            translationCache.set(original, null);
            translationQueue.push({ original, lang: postLanguage(element), card });
            pumpTranslations();
        }
    }
}

// A person's bio in another language than the system's is shown translated too. X does not say which language a
// bio is in: the app tells (with the system's language recognition), and leaves one already in the system's
// language as it is. Chinese is told here when it is the target, so most bios need not be asked about. The card has
// no room for a note under the bio: a mark beside the handle tells it is translated, and switches to the original.
const personTranslations = new WeakMap(); // card -> { original, result }

function translatePerson(card) {
    const bio = card.querySelector('.x-reader-person-bio');
    const original = bio?.textContent || '';
    if (!/\p{L}/u.test(original) || card.querySelector('.x-reader-person-translated')) return;
    if (targetBase === 'zh' && /\p{Script=Han}/u.test(original) &&
        !/[\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]/u.test(original)) return;
    const cached = translationCache.get(original);
    if (cached) {
        showPersonTranslation(card, original, cached);
    } else if (cached === undefined) {
        translationCache.set(original, null);
        translationQueue.push({ original, lang: '', card });
        pumpTranslations();
    }
}

function showPersonTranslation(card, original, result) {
    const bio = card.querySelector('.x-reader-person-bio');
    const handle = card.querySelector('.x-reader-person-handle');
    if (!bio || !handle || bio.textContent !== original) return;
    personTranslations.set(card, { original, result });
    // Drawn anew when X changes the person (displayPerson), which takes the mark away with the rest.
    if (!card.querySelector('.x-reader-person-translated')) {
        const mark = el('span', 'x-reader-person-translated');
        mark.setAttribute('role', 'button');
        handle.append(mark);
    }
    renderPersonTranslation(card);
}

function renderPersonTranslation(card) {
    const state = personTranslations.get(card);
    const bio = card.querySelector('.x-reader-person-bio');
    const mark = card.querySelector('.x-reader-person-translated');
    if (!state || !bio || !mark) return;
    const showOriginal = showingOriginal.has(state.original);
    bio.textContent = showOriginal ? state.original : state.result.text;
    const language = languageName(state.result.language);
    const source = uiChinese
        ? `由 ${state.result.provider} 翻译${language ? `（${language}）` : ''}`
        : `Translated from ${language || 'another language'} by ${state.result.provider}`;
    mark.textContent = showOriginal ? L('原文', 'Original') : L('译', 'Translated');
    mark.title = showOriginal ? `${L('显示译文', 'Show translation')} · ${source}` : `${source} · ${L('显示原文', 'Show original')}`;
}

function togglePersonTranslation(card) {
    const state = personTranslations.get(card);
    if (!state) return;
    if (showingOriginal.has(state.original)) showingOriginal.delete(state.original);
    else showingOriginal.add(state.original);
    renderPersonTranslation(card);
}

// Called when a translation language becomes available (e.g. Apple's language pack finished downloading).
function retryTranslations(root) {
    for (const [original, value] of translationCache) {
        if (value === false) translationCache.delete(original);
    }
    translationAttempts.clear();
    translationPausedUntil.clear();
    for (const card of root.querySelectorAll('.x-reader-card')) translateCard(card);
}

let translationWake;

function pumpTranslations() {
    const now = Date.now();
    const deferred = [];
    while (activeTranslations < 2 && translationQueue.length) {
        const item = translationQueue.shift();
        if ((translationPausedUntil.get(item.lang) || 0) > now) {
            deferred.push(item);
            continue;
        }
        const { original, lang, card } = item;
        activeTranslations++;
        bridge.invoke('reader:translate', original, lang).then(value => {
            translationAttempts.delete(original);
            // Electron answers with a string (Google); the native app with { text, provider }.
            const result = typeof value === 'string' ? { text: value, provider: 'Google' } : value;
            if (typeof result?.text !== 'string' || !result.text.trim()) {
                translationCache.set(original, false);
                return;
            }
            if (translationCache.size > 1000) translationCache.delete(translationCache.keys().next().value);
            translationCache.set(original, result);
            // A person's card may be waiting to join the grid: it is ready for when it does.
            if (card.classList.contains('x-reader-person')) return showPersonTranslation(card, original, result);
            if (!card.isConnected) return;
            for (const element of card.querySelectorAll('[data-testid="tweetText"]')) {
                if (element.textContent === original && needsTranslation(element)) showTranslation(element, original, result);
            }
        }).catch(() => {
            // Failed (e.g. rate limited): back off, then retry this text a few times before giving up.
            const attempts = (translationAttempts.get(original) || 0) + 1;
            translationAttempts.set(original, attempts);
            translationPausedUntil.set(lang, Math.max(translationPausedUntil.get(lang) || 0, Date.now() + 15000 * attempts));
            if (attempts < 4) translationQueue.push(item);
            else translationCache.set(original, false);
        }).finally(() => {
            activeTranslations--;
            pumpTranslations();
        });
    }
    translationQueue.unshift(...deferred);
    // Wake up when the earliest paused language may continue.
    const resume = Math.min(...translationQueue.map(item => translationPausedUntil.get(item.lang) || 0).filter(time => time > now));
    if (Number.isFinite(resume)) {
        clearTimeout(translationWake);
        translationWake = setTimeout(pumpTranslations, resume - now + 50);
    }
}

function copyCardContent(source, read) {
    const copy = source.cloneNode(true);
    copy.classList.add('x-reader-card-content');
    // Keep the original inherited text color, and the theme it belongs to, before adapting it to the reader theme.
    copy.style.color = read.color;
    copy.dataset.sourceTheme = read.theme;
    copy.tabIndex = -1;
    for (const element of copy.querySelectorAll('a, button, input, [tabindex], [contenteditable]')) {
        element.tabIndex = -1;
    }
    copy.querySelectorAll('script, iframe, object, embed').forEach(element => element.remove());
    // A copied video keeps only its poster. X plays its videos through a MediaSource (a blob: address), which only one
    // element can hold: a copy loading the same address failed, and took the source from X's own player, which then
    // fetched its segments again, changed the post and had it copied again — hundreds of requests a second, until X
    // took the app for a bot and stopped starting up on the next page load. The copies could never play anyway.
    for (const video of copy.querySelectorAll('video')) {
        video.autoplay = false;
        video.preload = 'none';
        video.removeAttribute('src');
        video.querySelectorAll('source').forEach(source => source.remove());
    }
    return copy;
}
