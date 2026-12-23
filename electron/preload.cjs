/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// What the control window's page (`createWindow` in main.ts) can ask of the main process, as
// `window.mytv`. The page runs sandboxed, with no Node and no `ipcRenderer`, so this list is all it
// can reach. Each call names its own channel, because passing the channel through would give the page
// every one.
//
// CommonJS and not bundled, because a sandboxed preload cannot be an ES module. It is packed as it is
// (`build.files` in package.json).

const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("mytv", {
  openDataDir: () => ipcRenderer.send("open-data-dir"),
  openExternalUrl: (url) => ipcRenderer.send("open-external-url", url),
  restartApp: () => ipcRenderer.send("restart-app"),
  deviceSetup: () => ipcRenderer.invoke("device-setup"),
  acknowledgeCertificate: (sha256) => ipcRenderer.invoke("acknowledge-certificate", sha256),
  testTmdbKey: (key) => ipcRenderer.invoke("tmdb-test-key", key),
  loadSettings: () => ipcRenderer.invoke("settings-load"),
  saveSettings: (updates) => ipcRenderer.invoke("settings-save", updates),
  loadTravelMode: () => ipcRenderer.invoke("travel-mode-load"),
  setTravelMode: (on) => ipcRenderer.invoke("travel-mode-set", on),
  loadLoginItem: () => ipcRenderer.invoke("login-item-load"),
  setLoginItem: (on) => ipcRenderer.invoke("login-item-set", on),
  onLoginItemChanged: (listener) => {
    ipcRenderer.on("login-item-changed", () => listener());
  },
  onStartupLog: (listener) => {
    ipcRenderer.on("startup-log", (_event, payload) => listener(payload));
  },
  onStartupState: (listener) => {
    ipcRenderer.on("startup-state", (_event, payload) => listener(payload));
  },
});
