// The only bridge between the store page and the PC: named actions on app ids, nothing else.
"use strict";
const { contextBridge, ipcRenderer } = require("electron");

const info = ipcRenderer.sendSync("novrin:info");
contextBridge.exposeInMainWorld("novrin", {
  platform: info.platform,
  version: info.version,
  siteUrl: info.siteUrl,
  appsDir: info.appsDir,
  settings: info.settings,
  installed: () => ipcRenderer.invoke("novrin:installed"),
  install: (id) => ipcRenderer.invoke("novrin:install", String(id)),
  uninstall: (id) => ipcRenderer.invoke("novrin:uninstall", String(id)),
  open: (id) => ipcRenderer.invoke("novrin:open", String(id)),
  openGuide: (id) => ipcRenderer.invoke("novrin:guide", String(id)),
  selfUpdate: () => ipcRenderer.invoke("novrin:self-update"),
  checkUpdates: () => ipcRenderer.invoke("novrin:check-updates"),
  setSetting: (key, value) => ipcRenderer.invoke("novrin:set-setting", String(key), Boolean(value)),
  onProgress: (fn) => ipcRenderer.on("novrin:progress", (_e, p) => fn(p)),
  onInstalledChanged: (fn) => ipcRenderer.on("novrin:installed-changed", () => fn()),
});
