const { app, BrowserWindow, WebContentsView, ipcMain } = require('electron');
const { join } = require('node:path');
const { readFileSync } = require('node:fs');

const home = 'https://x.com/home';
const login = 'https://x.com/i/flow/login';
const partition = 'persist:x-reader-chromium';
const headerHeight = 58;
const timelineCSS = readFileSync(join(__dirname, 'timeline.css'), 'utf8');

function isXPage(url) {
    const parsed = URL.parse(url);
    return parsed?.origin === 'https://x.com' || parsed?.origin === 'https://www.x.com';
}

function makeWebPanel(preload) {
    const webPreferences = { partition, sandbox: true, contextIsolation: true, nodeIntegration: false };
    if (preload) webPreferences.preload = join(__dirname, preload);
    const panel = new WebContentsView({ webPreferences });
    // Web login flows may open a popup. Keep privileges disabled in those windows too.
    panel.webContents.setWindowOpenHandler(({ url }) => ({
        action: url === 'about:blank' || URL.parse(url)?.protocol === 'https:' ? 'allow' : 'deny',
        overrideBrowserWindowOptions: {
            autoHideMenuBar: true,
            webPreferences: { partition, sandbox: true, contextIsolation: true, nodeIntegration: false, preload: undefined }
        }
    }));
    return panel;
}

function createWindow() {
    const window = new BrowserWindow({
        title: 'MPostGrid',
        width: 1190,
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
    const feed = makeWebPanel('timeline-preload.js');
    let detail;
    window.contentView.addChildView(feed);

    const layout = () => {
        const [width, height] = window.getContentSize();
        feed.setBounds({ x: 0, y: headerHeight, width, height: height - headerHeight });
    };
    const updateStatus = (text) => {
        if (!window.webContents.isDestroyed()) window.webContents.send('reader:status', text);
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
        if (destination === 'home') feed.webContents.loadURL(home).catch(() => {});
        if (destination === 'login') feed.webContents.loadURL(login).catch(() => {});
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
    window.on('resize', layout);
    window.on('closed', () => {
        ipcMain.removeListener('reader:feed', navigateFeed);
        ipcMain.removeListener('reader:startup-stall', handleStartupStall);
        ipcMain.removeListener('reader:open-post', openPost);
        if (!feed.webContents.isDestroyed()) feed.webContents.close();
    });
    feed.webContents.on('did-fail-load', (_event, code, description, _url, mainFrame) => {
        if (mainFrame && code !== -3) updateStatus('X 网页加载失败 · ' + description);
    });
    feed.webContents.on('dom-ready', () => {
        if (isXPage(feed.webContents.getURL())) feed.webContents.insertCSS(timelineCSS).catch(() => {});
    });
    feed.webContents.on('did-finish-load', () => updateStatus('点击卡片查看原帖'));

    layout();
    window.loadFile(join(__dirname, 'index.html'))
        .then(() => feed.webContents.loadURL(home)).catch(() => {});
}

// Retain the existing Chromium profile after changing the packaged app name.
app.setPath('userData', join(app.getPath('appData'), 'X Reader'));

if (!app.requestSingleInstanceLock()) {
    app.quit();
} else {
    app.whenReady().then(createWindow);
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
