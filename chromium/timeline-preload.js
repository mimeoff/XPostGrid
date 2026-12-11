const { ipcRenderer } = require('electron');

const xOrigins = ['https://x.com', 'https://www.x.com'];
if (xOrigins.includes(location.origin) && process.isMainFrame) {
    window.addEventListener('DOMContentLoaded', startReader, { once: true });
}

function startReader() {
    const panel = document.createElement('section');
    panel.id = 'x-reader-panel';
    panel.setAttribute('aria-label', 'X 帖子卡片');
    panel.hidden = true;

    const grid = document.createElement('div');
    grid.className = 'x-reader-grid';
    const loadStatus = document.createElement('p');
    loadStatus.className = 'x-reader-load-status';
    loadStatus.setAttribute('role', 'status');
    panel.append(grid, loadStatus);
    document.body.append(panel);

    let enabled = true;
    let timelineKey = '';
    let scheduled = false;
    let loadTimer;
    let loading = false;
    const cards = new Map();
    const dirtyArticles = new WeakSet();
    const cardSizes = new ResizeObserver(positionCards);

    function sync() {
        if (!/^\/home\/?$/.test(location.pathname)) {
            panel.hidden = true;
            finishLoading();
            return;
        }

        const primary = document.querySelector('[data-testid="primaryColumn"]');
        const activeTab = primary?.querySelector('[role="tab"][aria-selected="true"]');
        const nextKey = activeTab?.getAttribute('href') || activeTab?.innerText || '';
        if (nextKey !== timelineKey) {
            timelineKey = nextKey;
            finishLoading();
            cardSizes.disconnect();
            cards.clear();
            grid.replaceChildren();
            panel.scrollTop = 0;
        }

        if (enabled && primary) {
            for (const article of primary.querySelectorAll('article[data-testid="tweet"]')) {
                const path = postPath(article);
                if (!path) continue;
                const existing = cards.get(path);
                if (existing) {
                    if (existing.source.deref() !== article || dirtyArticles.has(article)) {
                        displayPost(existing.card, article);
                        existing.source = new WeakRef(article);
                    }
                } else {
                    const card = makeCard(article, path);
                    cards.set(path, { card, source: new WeakRef(article) });
                    grid.append(card);
                    cardSizes.observe(card, { box: 'border-box' });
                }
                dirtyArticles.delete(article);
            }
        }
        panel.hidden = !enabled || cards.size === 0 || Boolean(document.querySelector('[role="dialog"]'));
        if (loading && (panel.hidden || !nearBottom())) finishLoading();
    }

    function scheduleSync() {
        if (scheduled) return;
        scheduled = true;
        requestAnimationFrame(() => {
            scheduled = false;
            sync();
        });
    }

    function nearBottom() {
        return panel.scrollHeight - panel.scrollTop - panel.clientHeight <= 64;
    }

    function finishLoading() {
        clearTimeout(loadTimer);
        loading = false;
        loadStatus.textContent = '';
    }

    function advanceTimeline(stepsLeft) {
        if (panel.hidden || !nearBottom() || stepsLeft === 0) {
            finishLoading();
            return;
        }

        const before = window.scrollY;
        // X still fetches posts in response to scrolling its original timeline.
        window.scrollBy({ top: Math.max(window.innerHeight * 0.85, 400), behavior: 'instant' });
        scheduleSync();
        if (window.scrollY === before) {
            // Give X's pending network request time to add another page.
            loadTimer = setTimeout(() => {
                if (window.scrollY < document.scrollingElement.scrollHeight - window.innerHeight - 2) {
                    advanceTimeline(stepsLeft - 1);
                } else {
                    finishLoading();
                }
            }, 2000);
            return;
        }
        loadTimer = setTimeout(() => advanceTimeline(stepsLeft - 1), 500);
    }

    function loadWhenNearBottom() {
        if (loading || panel.hidden || !nearBottom()) return;
        loading = true;
        loadStatus.textContent = '正在加载更多帖子…';
        advanceTimeline(5);
    }

    panel.addEventListener('scroll', loadWhenNearBottom, { passive: true });
    panel.addEventListener('wheel', event => {
        if (event.deltaY > 0) loadWhenNearBottom();
    }, { passive: true });

    ipcRenderer.on('reader:toggle-layout', () => {
        enabled = !enabled;
        sync();
    });
    new MutationObserver(records => {
        const sourceChanges = records.filter(record => !panel.contains(record.target));
        for (const { target } of sourceChanges) {
            const element = target instanceof Element ? target : target.parentElement;
            const article = element?.closest('article[data-testid="tweet"]');
            if (article) dirtyArticles.add(article);
        }
        if (sourceChanges.length) scheduleSync();
    }).observe(document.body, {
        childList: true,
        subtree: true,
        characterData: true,
        attributes: true,
        attributeFilter: ['aria-selected', 'aria-label', 'src', 'poster']
    });
    window.addEventListener('popstate', scheduleSync);
    sync();

    window.setTimeout(() => {
        const root = document.getElementById('react-root');
        const hasPageContent = document.querySelector('main, input, [role="dialog"]');
        const logoOnly = document.querySelector('svg') && document.body.innerText.trim().length < 12;
        if (!hasPageContent && (root?.childElementCount === 0 || logoOnly)) {
            ipcRenderer.send('reader:startup-stall');
        }
    }, 12000);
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
    const permalink = article.querySelector('[data-testid="User-Name"] time')?.closest('a');
    const url = permalink && URL.parse(permalink.href);
    if (url?.origin !== location.origin || !/^\/[A-Za-z0-9_]+\/status\/\d+$/.test(url.pathname)) return null;
    return url.pathname;
}

function makeCard(article, path) {
    const card = document.createElement('div');
    card.className = 'x-reader-card';
    card.tabIndex = 0;
    card.setAttribute('role', 'link');
    const openPost = () => ipcRenderer.send('reader:open-post', path);
    card.addEventListener('click', openPost);
    card.addEventListener('keydown', event => {
        if (event.key === 'Enter') {
            event.preventDefault();
            openPost();
        }
    });
    displayPost(card, article);
    return card;
}

function displayPost(card, article) {
    const copy = article.cloneNode(true);
    // Display X's full card. Its interactive controls remain usable in the live original post.
    copy.inert = true;
    copy.querySelectorAll('script, iframe, object, embed').forEach(element => element.remove());
    for (const video of copy.querySelectorAll('video')) {
        video.autoplay = false;
        video.preload = 'none';
    }
    const author = article.querySelector('[data-testid="User-Name"]')?.innerText.split('\n')[0]?.trim();
    card.setAttribute('aria-label', author ? `打开 ${author} 的原帖` : '打开原帖');
    card.replaceChildren(copy);
}
