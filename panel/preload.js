const { contextBridge, ipcRenderer } = require('electron');

const call = (name) => (...args) => ipcRenderer.invoke(`minecut:${name}`, ...args);

contextBridge.exposeInMainWorld('minecut', {
  source: call('source'),
  browse: call('browse'),
  analyze: call('analyze'),
  cancel: call('cancel'),
  seek: call('seek'),
  build: call('build'),
  // True in the desktop app, where Resolve is a separate program and cannot be steered.
  desktop: process.argv.includes('--minecut-desktop'),
  onTimeline: (listener) => ipcRenderer.on('minecut:timeline', () => listener()),
  onProgress: (listener) => ipcRenderer.on('minecut:progress', (_event, data) => listener(data)),
});
