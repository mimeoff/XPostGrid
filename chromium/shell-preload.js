const { ipcRenderer } = require('electron');

window.addEventListener('DOMContentLoaded', () => {
    for (const button of document.querySelectorAll('button[data-destination]')) {
        button.addEventListener('click', () => ipcRenderer.send('reader:feed', button.dataset.destination));
    }
    const status = document.getElementById('status');
    if (status) ipcRenderer.on('reader:status', (_event, text) => { status.textContent = text; });
    document.getElementById('close-post')?.addEventListener('click', () => ipcRenderer.send('reader:close-post'));
});
