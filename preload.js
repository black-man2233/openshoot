const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('openShoot', {
  arm: nudge => ipcRenderer.send('arm', nudge),
  onShot: handler => ipcRenderer.on('shot', () => handler()),
  onStatus: handler => ipcRenderer.on('status', (_event, text) => handler(text)),
  onIndicator: handler => ipcRenderer.on('indicator', (_event, text) => handler(text)),
});
