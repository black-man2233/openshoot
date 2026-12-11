const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('openShoot', {
  equip: nudge => ipcRenderer.send('equip', nudge),
  onFire: handler => ipcRenderer.on('fire', (_event, hand) => handler(hand)),
  onStatus: handler => ipcRenderer.on('status', (_event, text) => handler(text)),
  onEquipped: handler => ipcRenderer.on('equipped', (_event, quips) => handler(quips)),
});
