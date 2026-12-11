const { app, BrowserWindow, WebContentsView, ipcMain, nativeTheme } = require('electron');
const { join } = require('node:path');
const { readFileSync, renameSync, writeFileSync } = require('node:fs');

const home = 'https://x.com/home';
const login = 'https://x.com/i/flow/login';
const partition = 'persist:x-reader-chromium';
const headerHeight = 58;

// Google's web translation endpoint. Returns '' for text that is already Chinese and throws on failure.
// Node's fetch is used on purpose: Google answers Chromium's network stack (net.fetch) with 429.
async function translateToChinese(text) {
    const response = await fetch('https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN&dt=t', {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8' },
        body: new URLSearchParams({ q: text }).toString(),
        signal: AbortSignal.timeout(10000)
    });
    if (!response.ok) throw new Error('Google Translate HTTP ' + response.status);
    const data = await response.json();
    if (typeof data?.[2] === 'string' && data[2].toLowerCase().startsWith('zh')) return '';
    if (!Array.isArray(data?.[0])) throw new Error('Unexpected Google Translate response');
    const translation = data[0].map(part => part?.[0] ?? '').join('');
    return translation.trim() ? translation : '';
}
const destinations = new Map([
    ['home', home],
    ['explore', 'https://x.com/explore'],
    ['notifications', 'https://x.com/notifications'],
    ['messages', 'https://x.com/messages'],
    ['bookmarks', 'https://x.com/i/bookmarks'],
    ['lists', 'https://x.com/i/lists'],
    ['compose', 'https://x.com/compose/post'],
    ['login', login]
]);
const embeddedContentCSS = readFileSync(join(__dirname, 'embedded-content.css'), 'utf8');
const timelineCSS = readFileSync(join(__dirname, 'timeline.css'), 'utf8') +
    `
@scope (.x-reader-analytics-page) {
${embeddedContentCSS}}
`;

function isXPage(url) {
    const parsed = URL.parse(url);
    return parsed?.origin === 'https://x.com' || parsed?.origin === 'https://www.x.com';
}

function makeWebPanel(preload, redirectPopup) {
    const webPreferences = { partition, sandbox: true, contextIsolation: true, nodeIntegration: false };
    if (preload) webPreferences.preload = join(__dirname, preload);
    const panel = new WebContentsView({ webPreferences });
    // Web login flows may open a popup. Keep privileges disabled in those windows too.
    panel.webContents.setWindowOpenHandler(({ url }) => {
        if (redirectPopup?.(url)) return { action: 'deny' };
        return {
            action: url === 'about:blank' || URL.parse(url)?.protocol === 'https:' ? 'allow' : 'deny',
            overrideBrowserWindowOptions: {
                autoHideMenuBar: true,
                webPreferences: { partition, sandbox: true, contextIsolation: true, nodeIntegration: false, preload: undefined }
            }
        };
    });
    return panel;
}

function createWindow() {
    const window = new BrowserWindow({
        title: 'XPostGrid',
        width: 1440,
        height: 790,
        minWidth: 770,
        minHeight: 500,
        webPreferences: {
            preload: join(__dirname, 'shell-preload.js'),
            sandbox: true,
            contextIsolation: true,
            nodeIntegration: false
        }
    });
    let studioRequestUntil = 0;
    let studioClick;
    const redirectStudioPopup = url => {
        if (!isXPage(url)) return false;
        const path = URL.parse(url).pathname;
        if (Date.now() > studioRequestUntil && !/\/(?:creator[-_]?studio|creator_hub|creators\/studio)(?:\/|$)/i.test(path)) return false;
        studioRequestUntil = 0;
        setImmediate(() => {
            if (!contents.isDestroyed()) contents.loadURL(url).catch(() => {});
        });
        return true;
    };
    const feed = makeWebPanel('timeline-preload.js', redirectStudioPopup);
    const contents = feed.webContents;
    const shell = window.webContents;
    let detail;
    window.contentView.addChildView(feed);

    const sidebarFile = join(app.getPath('userData'), 'sidebar.json');
    let sidebarHidden = false;
    try {
        sidebarHidden = JSON.parse(readFileSync(sidebarFile, 'utf8')).hidden === true;
    } catch {
        // Show the sidebar on first launch.
    }
    const layout = () => {
        const [width, height] = window.getContentSize();
        const sidebarWidth = sidebarHidden ? 0 : width < 980 ? 68 : 188;
        feed.setBounds({ x: sidebarWidth, y: headerHeight, width: width - sidebarWidth, height: height - headerHeight });
    };
    const updateStatus = (text) => {
        if (!shell.isDestroyed()) shell.send('reader:status', text);
    };

    let retriedStartup = false;
    const handleStartupStall = (event) => {
        if (event.sender !== feed.webContents || event.senderFrame !== feed.webContents.mainFrame ||
            !isXPage(event.senderFrame?.url)) return;
        if (retriedStartup) {
            updateStatus('X 仍停在启动画面，可以点「刷新」重试');
            return;
        }
        retriedStartup = true;
        updateStatus('X 网页启动超时，正在重新加载…');
        feed.webContents.reloadIgnoringCache();
    };

    const navigateFeed = (event, destination) => {
        if (event.sender !== window.webContents || event.senderFrame !== window.webContents.mainFrame) return;
        if (destination === 'layout') {
            if (isXPage(feed.webContents.getURL())) feed.webContents.send('reader:toggle-layout');
            return;
        }
        retriedStartup = false;
        if (destination === 'reload') {
            updateStatus('正在重新加载 X 网页和脚本…');
            feed.webContents.reloadIgnoringCache();
        }
        if (destination === 'profile') {
            if (isXPage(contents.getURL())) contents.send('reader:native-nav', destination);
            return;
        }
        const url = destinations.get(destination);
        if (url) contents.loadURL(url).catch(() => {});
    };
    const validFeed = event => event.sender === contents && event.senderFrame === contents.mainFrame &&
        isXPage(event.senderFrame?.url);
    contents.ipc.handle('reader:translate', async (event, text) => {
        if (!validFeed(event) || typeof text !== 'string' || !text.trim() || text.length > 5000) return '';
        return translateToChinese(text);
    });
    contents.ipc.handle('reader:open-studio', (event, href) => {
        if (!validFeed(event)) return true;
        if (typeof href === 'string' && href.length <= 2000 && isXPage(href)) {
            const url = URL.parse(href);
            if (url.pathname.startsWith('/i/') && !url.username && !url.password) {
                contents.loadURL(url.href).catch(() => {});
                return true;
            }
        }
        studioRequestUntil = Date.now() + 4000;
        return false;
    });
    contents.on('did-create-window', (child, details) => {
        if (Date.now() > studioRequestUntil || details.url !== 'about:blank') return;
        child.webContents.on('will-navigate', (event, url) => {
            if (!redirectStudioPopup(url)) return;
            event.preventDefault();
            child.close();
        });
    });
    const receiveTopics = (event, topics) => {
        if (!validFeed(event) || !Array.isArray(topics) || topics.length > 80) return;
        if (!topics.every(topic => typeof topic?.id === 'string' && topic.id.length <= 1024 &&
            typeof topic.label === 'string' && topic.label.length <= 120 && typeof topic.selected === 'boolean' &&
            (topic.group === undefined || ['节目', '工具', '支持'].includes(topic.group)) &&
            (topic.description === undefined || (typeof topic.description === 'string' && topic.description.length <= 240)))) return;
        shell.send('reader:topics', topics);
    };
    const receiveMore = (event, labels) => {
        if (!validFeed(event) || !Array.isArray(labels) || labels.length > 40 ||
            !labels.every(label => typeof label === 'string' && label.length <= 160)) return;
        shell.send('reader:more-items', labels);
    };
    shell.ipc.on('reader:more-select', (event, label) => {
        if (event.senderFrame === shell.mainFrame && typeof label === 'string' &&
            label.length > 0 && label.length <= 160 && isXPage(contents.getURL())) contents.send('reader:more-select', label);
    });
    const updateNavigation = () => {
        const currentURL = contents.getURL();
        const url = URL.parse(currentURL);
        const path = isXPage(currentURL) ? url.pathname : '';
        const notifications = /^\/notifications(?:\/|$)/.test(path);
        const active = notifications ? 'notifications' : path === '/i/chat' ? 'messages' :
            [...destinations].find(([, destination]) => URL.parse(destination).pathname === path)?.[0];
        shell.send('reader:navigation', active || '');
    };
    shell.ipc.on('reader:topic-select', (event, id) => {
        if (event.senderFrame !== shell.mainFrame || typeof id !== 'string' ||
            id.length > 1024 || !isXPage(contents.getURL())) return;
        if (id.startsWith('studio:')) studioClick = { id, expires: Date.now() + 1500 };
        contents.send('reader:topic-select', id);
    });
    contents.ipc.on('reader:studio-target', (event, id, x, y) => {
        if (!validFeed(event) || studioClick?.id !== id || studioClick.expires < Date.now()) return;
        studioClick = undefined;
        const { width, height } = feed.getBounds();
        if (!Number.isInteger(x) || !Number.isInteger(y) || x < 0 || y < 0 || x >= width || y >= height) return;
        contents.focus();
        contents.sendInputEvent({ type: 'mouseMove', x, y });
        for (const type of ['mouseDown', 'mouseUp']) {
            contents.sendInputEvent({ type, x, y, button: 'left', clickCount: 1 });
        }
    });
    const setSidebar = hidden => {
        sidebarHidden = hidden;
        layout();
        if (!shell.isDestroyed()) shell.send('reader:sidebar', hidden);
        try {
            writeFileSync(sidebarFile + '.tmp', JSON.stringify({ hidden }));
            renameSync(sidebarFile + '.tmp', sidebarFile);
        } catch {
            // The layout still changes for this session.
        }
    };
    shell.ipc.on('reader:sidebar-toggle', event => {
        if (event.senderFrame === shell.mainFrame) setSidebar(!sidebarHidden);
    });
    // ⌘\ toggles the sidebar whether the shell or the timeline has focus.
    for (const target of [shell, contents]) {
        target.on('before-input-event', (inputEvent, input) => {
            const modifier = process.platform === 'darwin' ? input.meta : input.control;
            if (input.type === 'keyDown' && modifier && !input.alt && !input.shift && input.code === 'Backslash') {
                inputEvent.preventDefault();
                setSidebar(!sidebarHidden);
            }
        });
    }
    shell.ipc.on('reader:theme', (event, theme) => {
        if (event.senderFrame !== shell.mainFrame || !['dark', 'light'].includes(theme)) return;
        nativeTheme.themeSource = theme;
        shell.send('reader:theme', theme);
        try {
            const file = join(app.getPath('userData'), 'theme.json');
            writeFileSync(file + '.tmp', JSON.stringify({ theme }));
            renameSync(file + '.tmp', file);
        } catch {
            updateStatus('主题已切换，本次未能保存偏好');
        }
    });
    const openNotification = (event, destination) => {
        if (!validFeed(event) || !/^\/notifications(?:\/|$)/.test(URL.parse(event.senderFrame.url).pathname) ||
            typeof destination !== 'string' || destination.length > 2000) return;
        const url = URL.parse(destination, home);
        if (url?.origin === 'https://x.com' && !url.username && !url.password) contents.loadURL(url.href).catch(() => {});
    };
    const nativeLinkUnavailable = event => {
        if (validFeed(event)) updateStatus('此入口需要先登录 X，或在原网页中打开');
    };
    const openPost = (event, path) => {
        if (event.sender !== feed.webContents || !event.senderFrame ||
            !isXPage(event.senderFrame.url) || typeof path !== 'string' ||
            !/^\/[A-Za-z0-9_]+\/status\/\d+$/.test(path)) return;

        if (detail && !detail.isDestroyed()) {
            detail.focus();
            return;
        }
        const [width, height] = window.getContentSize();
        detail = new BrowserWindow({
            parent: window,
            modal: true,
            title: 'X 原帖',
            width: Math.min(920, width - 48),
            height: Math.min(820, height - 48),
            show: false,
            webPreferences: {
                preload: join(__dirname, 'shell-preload.js'),
                sandbox: true,
                contextIsolation: true,
                nodeIntegration: false
            }
        });
        const postWindow = detail;
        const post = makeWebPanel();
        post.webContents.on('dom-ready', () => {
            if (isXPage(post.webContents.getURL())) post.webContents.insertCSS(embeddedContentCSS).catch(() => {});
        });
        postWindow.contentView.addChildView(post);
        const layoutPost = () => {
            const [postWidth, postHeight] = postWindow.getContentSize();
            post.setBounds({ x: 0, y: headerHeight, width: postWidth, height: Math.max(0, postHeight - headerHeight) });
        };
        postWindow.on('resize', layoutPost);
        layoutPost();
        postWindow.once('ready-to-show', () => postWindow.show());
        postWindow.on('closed', () => {
            detail = undefined;
            if (!post.webContents.isDestroyed()) post.webContents.close();
        });
        postWindow.webContents.ipc.on('reader:close-post', event => {
            if (event.senderFrame === postWindow.webContents.mainFrame) postWindow.close();
        });
        for (const contents of [postWindow.webContents, post.webContents]) {
            contents.on('before-input-event', (inputEvent, input) => {
                if (input.type === 'keyDown' && input.key === 'Escape') {
                    inputEvent.preventDefault();
                    postWindow.close();
                }
            });
        }
        postWindow.loadFile(join(__dirname, 'post.html'));
        post.webContents.loadURL(new URL(path, home).href).catch(error => {
            if (error.code !== 'ERR_ABORTED' && !postWindow.isDestroyed()) {
                postWindow.close();
                updateStatus('原帖加载失败，可以再点一次卡片');
            }
        });
    };

    ipcMain.on('reader:feed', navigateFeed);
    ipcMain.on('reader:startup-stall', handleStartupStall);
    ipcMain.on('reader:open-post', openPost);
    ipcMain.on('reader:open-notification', openNotification);
    ipcMain.on('reader:topics', receiveTopics);
    ipcMain.on('reader:more-items', receiveMore);
    ipcMain.on('reader:native-nav-unavailable', nativeLinkUnavailable);
    window.on('resize', layout);
    window.on('closed', () => {
        ipcMain.removeListener('reader:feed', navigateFeed);
        ipcMain.removeListener('reader:startup-stall', handleStartupStall);
        ipcMain.removeListener('reader:open-post', openPost);
        ipcMain.removeListener('reader:open-notification', openNotification);
        ipcMain.removeListener('reader:topics', receiveTopics);
        ipcMain.removeListener('reader:more-items', receiveMore);
        ipcMain.removeListener('reader:native-nav-unavailable', nativeLinkUnavailable);
        if (!feed.webContents.isDestroyed()) feed.webContents.close();
    });
    feed.webContents.on('did-fail-load', (_event, code, description, _url, mainFrame) => {
        if (mainFrame && code !== -3) updateStatus('X 网页加载失败 · ' + description);
    });
    feed.webContents.on('dom-ready', () => {
        if (isXPage(feed.webContents.getURL())) feed.webContents.insertCSS(timelineCSS).catch(() => {});
    });
    contents.on('did-navigate', () => {
        shell.send('reader:topics', []);
        updateNavigation();
    });
    contents.on('did-navigate-in-page', (_event, _url, isMainFrame) => {
        if (isMainFrame) updateNavigation();
    });
    contents.on('did-finish-load', () => updateStatus(''));

    layout();
    window.loadFile(join(__dirname, 'index.html'))
        .then(() => {
            shell.send('reader:theme', nativeTheme.themeSource);
            shell.send('reader:sidebar', sidebarHidden);
            return contents.loadURL(home);
        }).catch(() => {});
}

// Retain the existing Chromium profile after changing the packaged app name.
app.setPath('userData', join(app.getPath('appData'), 'X Reader'));

if (!app.requestSingleInstanceLock()) {
    app.quit();
} else {
    app.whenReady().then(() => {
        let theme = 'dark';
        try {
            if (JSON.parse(readFileSync(join(app.getPath('userData'), 'theme.json'), 'utf8')).theme === 'light') {
                theme = 'light';
            }
        } catch {
            // Use the theme in the selected design on first launch.
        }
        nativeTheme.themeSource = theme;
        createWindow();
    });
    app.on('second-instance', () => {
        const window = BrowserWindow.getAllWindows()[0];
        if (!window) return createWindow();
        if (window.isMinimized()) window.restore();
        window.focus();
    });
    app.on('activate', () => {
        if (BrowserWindow.getAllWindows().length === 0) createWindow();
    });
    app.on('window-all-closed', () => {
        if (process.platform !== 'darwin') app.quit();
    });
}
