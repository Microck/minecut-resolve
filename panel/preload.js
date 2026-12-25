const { contextBridge, ipcRenderer } = require('electron');

const call = (name) => (...args) => ipcRenderer.invoke(`minecut:${name}`, ...args);

contextBridge.exposeInMainWorld('minecut', {
  source: call('source'),
  browse: call('browse'),
  analyze: call('analyze'),
  cancel: call('cancel'),
  seek: call('seek'),
  build: call('build'),
  onProgress: (listener) => ipcRenderer.on('minecut:progress', (_event, data) => listener(data)),
});
