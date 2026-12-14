const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('openShoot', {
  equip: (nudge, weapon) => ipcRenderer.send('equip', nudge, weapon),
  onAim: handler => ipcRenderer.on('aim', (_event, point) => handler(point)),
  onFire: handler => ipcRenderer.on('fire', (_event, shot) => handler(shot)),
  onStatus: handler => ipcRenderer.on('status', (_event, text) => handler(text)),
  onEquipped: handler => ipcRenderer.on('equipped', (_event, loadout) => handler(loadout)),
});
