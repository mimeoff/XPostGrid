const { ipcRenderer } = require('electron');

function menuIcon(label) {
    const matches = [
        [/设置|設置|設定|隐私|隱私|settings|privacy/i, 'settings'],
        [/认证|認證|订阅|訂閱|premium|verified|subscriptions/i, 'check'],
        [/变现|變現|收益|moneti[sz]|earnings/i, 'earnings'],
        [/分析|创作者|創作者|analytics|creator/i, 'analytics'],
        [/显示|顯示|外观|外觀|display|appearance/i, 'display'],
        [/帮助|幫助|支援|help|support/i, 'help']
    ];
    return matches.find(([pattern]) => pattern.test(label))?.[1] || 'more';
}

window.addEventListener('DOMContentLoaded', () => {
    for (const button of document.querySelectorAll('button[data-destination]')) {
        button.addEventListener('click', () => ipcRenderer.send('reader:feed', button.dataset.destination));
    }
    const status = document.getElementById('status');
    if (status) ipcRenderer.on('reader:status', (_event, text) => { status.textContent = text; });
    document.getElementById('close-post')?.addEventListener('click', () => ipcRenderer.send('reader:close-post'));

    const sidebarToggle = document.querySelector('[data-sidebar-toggle]');
    if (sidebarToggle) {
        sidebarToggle.addEventListener('click', () => ipcRenderer.send('reader:sidebar-toggle'));
        ipcRenderer.on('reader:sidebar', (_event, hidden) => {
            document.body.classList.toggle('sidebar-hidden', hidden);
            const label = hidden ? '显示侧边栏' : '隐藏侧边栏';
            sidebarToggle.setAttribute('aria-label', label);
            sidebarToggle.title = label + '（⌘\\）';
            sidebarToggle.setAttribute('aria-expanded', String(!hidden));
            sidebarToggle.firstElementChild.className = 'icon icon-sidebar-' + (hidden ? 'expand' : 'collapse');
        });
    }

    const themeButtons = Array.from(document.querySelectorAll('button[data-theme]'));
    for (const button of themeButtons) {
        button.addEventListener('click', () => ipcRenderer.send('reader:theme', button.dataset.theme));
    }
    ipcRenderer.on('reader:theme', (_event, theme) => {
        for (const button of themeButtons) {
            button.setAttribute('aria-pressed', String(button.dataset.theme === theme));
        }
    });

    const links = document.querySelectorAll('.x-nav [data-destination]');
    ipcRenderer.on('reader:navigation', (_event, destination) => {
        for (const button of links) {
            if (button.dataset.destination === destination) button.setAttribute('aria-current', 'page');
            else button.removeAttribute('aria-current');
        }
    });

    const more = document.getElementById('more-items');
    if (more) {
        ipcRenderer.on('reader:more-items', (_event, items) => {
            const focusIndex = Array.from(more.children).indexOf(document.activeElement);
            more.replaceChildren(...items.map(label => {
                const button = document.createElement('button');
                button.type = 'button';
                button.title = label;
                button.setAttribute('aria-label', label);
                const icon = document.createElement('i');
                icon.className = 'icon icon-' + menuIcon(label);
                icon.setAttribute('aria-hidden', 'true');
                const text = document.createElement('span');
                text.textContent = label;
                button.append(icon, text);
                button.addEventListener('click', () => ipcRenderer.send('reader:more-select', label));
                return button;
            }));
            more.hidden = items.length === 0;
            if (focusIndex >= 0) more.children[focusIndex]?.focus();
        });
    }

    const nav = document.getElementById('topics');
    if (nav) {
        const buttons = new Map();
        ipcRenderer.on('reader:topics', (_event, topics) => {
            const studio = topics.some(item => item.group);
            nav.setAttribute('aria-label', studio ? '创作者工作室工具栏' : 'X 专题');
            nav.classList.toggle('studio-tools', studio);
            const remaining = new Set(buttons.keys());
            let position = nav.firstElementChild;
            for (const { id, label, selected, group, description } of topics) {
                remaining.delete(id);
                let button = buttons.get(id);
                if (!button) {
                    button = document.createElement('button');
                    button.type = 'button';
                    button.addEventListener('click', () => ipcRenderer.send('reader:topic-select', id));
                    buttons.set(id, button);
                }
                button.textContent = label;
                if (group) {
                    button.dataset.group = group;
                    button.title = description || label;
                    button.removeAttribute('aria-pressed');
                } else {
                    button.setAttribute('aria-pressed', String(selected));
                }
                if (button !== position) nav.insertBefore(button, position);
                position = button.nextElementSibling;
            }
            for (const id of remaining) {
                buttons.get(id).remove();
                buttons.delete(id);
            }
        });
    }
});
