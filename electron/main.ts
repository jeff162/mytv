/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import {
  app,
  BrowserWindow,
  shell,
  dialog,
  Menu,
  ipcMain,
  Tray,
  nativeImage,
  Notification,
} from "electron";
import path from "path";
import net from "net";
import os from "os";
import { fileURLToPath } from "url";
import fs from "fs";
import { createRequire } from "module";
import dotenv from "dotenv";
import {
  DESKTOP_SETTINGS,
  applyEnvUpdates,
  testTmdbKey,
  validateSettings,
} from "./desktopSettings";
import {
  LOGIN_ARGUMENT,
  loginItemState,
  repairLoginItem,
  setLoginItem,
  type LoginItemContext,
} from "./loginItem";
import { PORTABLE_PROGRAM_FOLDER, repairPortableShortcut } from "./portableShortcut";
import {
  claimInstance,
  conflictMessage,
  databaseClaim,
  mdnsClaim,
  portClaim,
  type InstanceOwnership,
} from "../shared/instanceLock";
import messages from "../shared/messages.json";
import protocol from "../shared/protocol.json";
import { qrCodeSvg } from "../shared/qrCode";
import { isTravelMode } from "../shared/travelMode";
import type { HttpsInfo } from "../src/lib/types";

const require = createRequire(import.meta.url);
const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

let userDataPath = "";
// Set by a restart begun while the window was hidden in the tray (`restartApp`), so the new instance
// stays in the tray too. Taken out before startupEnv is copied, or a later restart from the window
// would pass it on again.
const restartedHidden = process.env.MYTV_START_HIDDEN === "1";
delete process.env.MYTV_START_HIDDEN;
// A start at login (electron/loginItem.ts) goes straight to the tray too.
const startedAtLogin = process.argv.includes(LOGIN_ARGUMENT);
const startHidden = restartedHidden || startedAtLogin;
// Taken before any `.env` file is loaded: a setting named here comes from the system environment,
// which wins over every file, so the Settings panel shows it as fixed rather than offer an edit
// that would have no effect.
const startupEnv = { ...process.env };
const systemEnvKeys = new Set(Object.keys(startupEnv).filter((key) => startupEnv[key] !== ""));
// Saved settings that are read only at startup, so the running server still uses the old value.
// The panel shows these, so that what it shows is what the next start will use.
const savedForRestart: Record<string, string> = {};
let mainWindow: BrowserWindow | null = null;
let startupViewReady = false;
let pendingStartupLogs: Array<{ message: string; type: string }> = [];
let currentPort: number | null = null;
let serverStarted = false;
let releaseInstance = () => {};
let pendingWindowState: {
  heading?: string;
  dataFolder?: string;
  detailLabel?: string;
  detailUrl?: string | null;
} = {
  heading: "MyTV starting...",
  dataFolder: "Loading data folder...",
  detailLabel: "Accessible from:",
  detailUrl: null,
};

function getMdnsName() {
  return process.env.MDNS_NAME || "mytv";
}

function getMdnsHost() {
  return `${getMdnsName()}.local`;
}

function getPreferredPort() {
  return process.env.PORT ? parseInt(process.env.PORT, 10) : 3000;
}

// The tray icon (the Windows notification area, the macOS menu bar). The window is only a control
// panel for the household server, so on Windows and macOS closing it hides it and the server keeps
// running; the tray brings it back and is where MyTV is quit.
// - `quitting` is what lets the window close for real: set by Quit, by the system logging off or
//   shutting down, and by any other path through `before-quit`. Without it, a hidden window would
//   stop Windows from shutting down.
// - On macOS the Dock icon goes while the window is hidden, so MyTV lives in the menu bar only.
// - The first hide in each run says where MyTV went, because Windows puts a new tray icon in the
//   hidden overflow area and a closed window otherwise looks like a quit.
// - Linux keeps closing as quitting: tray support differs between desktops.
const usesTray = process.platform === "win32" || process.platform === "darwin";
let tray: Tray | null = null;
let quitting = false;
let hideNoticeShown = false;
const TRAVEL_MODE_KEY = "MYTV_TRAVEL_MODE";
// The address the window links to, which the tray's Open MyTV opens too. Null until the server runs.
let accessUrl: string | null = null;

function focusMainWindow() {
  if (!mainWindow || mainWindow.isDestroyed()) {
    return;
  }
  if (process.platform === "darwin") void app.dock?.show();
  if (mainWindow.isMinimized()) {
    mainWindow.restore();
  }
  mainWindow.show();
  mainWindow.focus();
}

function hideMainWindow() {
  if (!mainWindow || mainWindow.isDestroyed()) return;
  mainWindow.hide();
  if (process.platform === "darwin") app.dock?.hide();
  if (hideNoticeShown) return;
  hideNoticeShown = true;
  const title = "MyTV is still running";
  if (process.platform === "win32") {
    tray?.displayBalloon({
      iconType: "info",
      title,
      content:
        "Devices can still connect. Use the MyTV icon in the notification area to open MyTV or quit it. If you don't see the icon, click ^ next to the clock.",
    });
  } else if (Notification.isSupported()) {
    new Notification({
      title,
      body: "Devices can still connect. Use the MyTV icon in the menu bar to open MyTV or quit it.",
    }).show();
  }
}

// The tray icon has a badge while other devices can connect: from the moment the server is up, unless
// travel mode is on. The packaged app carries these in build/ (`build.files` in package.json), as it
// does icon.png, and scripts/gen-icons.js makes them. macOS draws a template image in the menu bar's
// own color, so its badge is a shape, set apart from the TV by a gap; Windows takes the .ico, whose
// small sizes are made for it, and the badge there is green. Electron picks the @1.5x and @2x files
// for a scaled display by their names.
function trayImage(badged: boolean) {
  const file =
    process.platform === "darwin"
      ? badged
        ? "trayConnectedTemplate.png"
        : "trayTemplate.png"
      : badged
        ? "trayConnected.png"
        : "icon.ico";
  const image = nativeImage.createFromPath(path.join(__dirname, "..", "build", file));
  if (process.platform === "darwin") image.setTemplateImage(true);
  return image;
}

function createTray() {
  tray = new Tray(trayImage(false));
  // On Windows a click on a tray icon opens its program and the menu is on right-click; on macOS
  // any click opens the menu.
  if (process.platform === "win32") tray.on("click", focusMainWindow);
  updateTray();
}

function updateTray() {
  if (!tray) return;
  const travelMode = isTravelMode();
  const devicesCanConnect = Boolean(accessUrl) && !travelMode;
  tray.setImage(trayImage(devicesCanConnect));
  tray.setToolTip(
    !accessUrl
      ? "MyTV is starting"
      : travelMode
        ? "MyTV: this computer only (travel mode)"
        : "MyTV: other devices can connect",
  );
  const status = !accessUrl
    ? "MyTV is starting"
    : travelMode
      ? "Running on this computer only (travel mode)"
      : `Running at ${accessUrl}`;
  tray.setContextMenu(
    Menu.buildFromTemplate([
      { label: status, enabled: false },
      { type: "separator" },
      {
        label: "Open MyTV in Browser",
        enabled: Boolean(accessUrl),
        click: () => {
          if (accessUrl) shell.openExternal(accessUrl).catch(() => {});
        },
      },
      { label: "Show MyTV Window", click: focusMainWindow },
      { type: "separator" },
      {
        // Electron has already flipped the check when click runs. Turning it off or on restarts
        // MyTV, so on success this menu is not seen again; on failure it is rebuilt as it was.
        label: "Travel mode (restarts MyTV)",
        type: "checkbox",
        checked: travelMode,
        enabled: !systemEnvKeys.has(TRAVEL_MODE_KEY),
        click: (item) => {
          const error = setTravelMode(item.checked);
          if (error) {
            dialog.showErrorBox("Travel mode was not changed", error);
            updateTray();
          }
        },
      },
      ...loginItemMenu(),
      { type: "separator" },
      { label: "Quit MyTV", click: () => app.quit() },
    ]),
  );
}

// Start at login is offered by the packaged app on Windows and macOS: a run from the repository
// would register Electron itself.
const loginItemOffered = usesTray && app.isPackaged;

function loginItemContext(): LoginItemContext {
  return {
    platform: process.platform,
    execPath: process.execPath,
    portable: process.platform === "win32" && portableFolder() !== null,
  };
}

function loginItemMenu(): Electron.MenuItemConstructorOptions[] {
  if (!loginItemOffered) return [];
  const state = loginItemState(loginItemContext());
  return [
    {
      label: "Start at login",
      type: "checkbox",
      checked: state.on,
      enabled: state.available,
      click: (item) => {
        const error = setLoginItem(loginItemContext(), item.checked);
        if (error) dialog.showErrorBox("Start at login was not changed", error);
        updateTray();
        mainWindow?.webContents.send("login-item-changed");
      },
    },
  ];
}

ipcMain.handle("login-item-load", () =>
  loginItemOffered ? loginItemState(loginItemContext()) : null,
);

ipcMain.handle("login-item-set", (_event, on: unknown) => {
  if (!loginItemOffered || typeof on !== "boolean") return { error: "Must be on or off." };
  const error = setLoginItem(loginItemContext(), on);
  updateTray();
  return { error, state: loginItemState(loginItemContext()) };
});

function getDbIdentity() {
  return path.resolve(process.env.DB_NAME || path.join(userDataPath, "mytv.db"));
}

// The locks the headless server takes too (shared/instanceLock.ts), so a desktop app and a server
// cannot run on the same database, port or mDNS name. Each is held for the app's life, and the
// system lets it go when the app ends, crash included.
function claimInstanceOwnership(): Promise<InstanceOwnership> {
  return claimInstance(
    [databaseClaim(getDbIdentity()), portClaim(getPreferredPort()), mdnsClaim(getMdnsName())],
    focusMainWindow,
  );
}

// Override console to capture startup logs
const oldLog = console.log;
const oldError = console.error;
const oldWarn = console.warn;

function stripAnsi(text: string) {
  return text.replace(/\x1b\[[0-9;]*m/g, "");
}

function appendLogToWindow(message: string, type: string) {
  if (!mainWindow || mainWindow.isDestroyed()) {
    return;
  }
  mainWindow.webContents.send("startup-log", { message, type });
}

function sendWindowState(payload: {
  heading?: string;
  dataFolder?: string;
  detailLabel?: string;
  detailUrl?: string | null;
}) {
  pendingWindowState = {
    ...pendingWindowState,
    ...payload,
  };
  if (!mainWindow || mainWindow.isDestroyed()) {
    return;
  }
  if (!startupViewReady) {
    return;
  }
  mainWindow.webContents.send("startup-state", payload);
}

function flushPendingLogs() {
  if (
    !startupViewReady ||
    !mainWindow ||
    mainWindow.isDestroyed() ||
    pendingStartupLogs.length === 0
  ) {
    return;
  }

  for (const entry of pendingStartupLogs) {
    appendLogToWindow(entry.message, entry.type);
  }
  pendingStartupLogs = [];
}

function logToWindow(msg: string, type: string) {
  const t = stripAnsi(msg);
  if (userDataPath) {
    try {
      fs.appendFileSync(
        path.join(userDataPath, "debug.log"),
        `[${new Date().toISOString()}] [${type}] ${t}\n`,
      );
    } catch (e) {}
  }
  if (!mainWindow || mainWindow.isDestroyed()) {
    return;
  }
  if (!startupViewReady) {
    pendingStartupLogs.push({ message: t, type });
    return;
  }
  appendLogToWindow(t, type);
}

console.log = function (...args) {
  const msg = args.map((a) => (typeof a === "object" ? JSON.stringify(a) : String(a))).join(" ");
  logToWindow(msg, "LOG");
  oldLog.apply(console, args);
};
console.error = function (...args) {
  const msg = args
    .map((a) =>
      typeof a === "object"
        ? a instanceof Error
          ? a.stack || String(a)
          : JSON.stringify(a)
        : String(a),
    )
    .join(" ");
  logToWindow(msg, "ERR");
  oldError.apply(console, args);
};

// --- 2. FIXED PORT CHECK ---
// Strictly uses the configured port to avoid database cross-talk
async function getPort(): Promise<number> {
  const preferredPort = getPreferredPort();
  return new Promise((resolve, reject) => {
    const server = net.createServer();
    server.once("error", (err: any) => {
      if (err.code === "EADDRINUSE") {
        reject(new Error(`Port ${preferredPort} is already in use by another application.`));
      } else {
        reject(err);
      }
    });
    server.once("listening", () => {
      server.close(() => resolve(preferredPort));
    });
    server.listen(preferredPort, "127.0.0.1");
  });
}

// For text placed in the window's markup.
function escapeHtml(text: string): string {
  return text.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
}

function createWindow() {
  startupViewReady = false;
  pendingStartupLogs = [];

  // The window's icon, which the title bar and taskbar show on Linux and Windows (macOS takes the
  // Dock icon from the .app). Windows gets the .ico, whose small sizes are made to fill the taskbar
  // button (scripts/gen-icons.js); given the PNG, it shrank the whole picture, transparent border
  // included, and the TV came out small. Path resolves both in dev (__dirname = repo/dist-electron,
  // so `../build/` reaches the repo's build dir) and in a packaged app, where both files are bundled
  // alongside the main script inside asar (see `build.files` in package.json).
  const iconPath = path.join(
    __dirname,
    "..",
    "build",
    process.platform === "win32" ? "icon.ico" : "icon.png",
  );

  mainWindow = new BrowserWindow({
    width: 700,
    height: 600,
    title: "MyTV Server",
    icon: fs.existsSync(iconPath) ? iconPath : undefined,
    webPreferences: {
      // Electron's defaults keep the page sandboxed, with no Node; this is all it can call. The
      // path resolves in dev and in a packaged app, as the icon's does.
      preload: path.join(__dirname, "..", "electron", "preload.cjs"),
    },
    resizable: true,
    autoHideMenuBar: true,
    show: !(usesTray && startHidden),
  });

  const template: any[] = [
    {
      label: "Edit",
      submenu: [
        { role: "undo" },
        { role: "redo" },
        { type: "separator" },
        { role: "cut" },
        { role: "copy" },
        { role: "paste" },
        { role: "selectAll" },
      ],
    },
  ];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));

  const logContextMenu = Menu.buildFromTemplate([{ role: "copy" }, { role: "selectAll" }]);

  // Whatever the window shows can call the preload, so it shows only the page built here. Anything else it
  // would open (a file dropped on it, a link) is refused; links meant for the browser go through
  // `open-external-url`.
  mainWindow.webContents.on("will-navigate", (event) => event.preventDefault());
  mainWindow.webContents.setWindowOpenHandler(() => ({ action: "deny" }));

  mainWindow.webContents.on("context-menu", () => {
    logContextMenu.popup({ window: mainWindow ?? undefined });
  });

  // --- 3. USER-SELECTABLE UI ---
  // Added 'user-select: text' to the log container for easier troubleshooting
  const BUTTON_STYLE =
    "background: #18181b; border: 1px solid #27272a; color: #a1a1aa; padding: 6px 12px; border-radius: 4px; cursor: pointer; font-size: 12px;";
  const PRIMARY_BUTTON_STYLE =
    "background: #2563eb; border: 1px solid #2563eb; color: #fafafa; padding: 6px 16px; border-radius: 4px; cursor: pointer; font-size: 12px;";
  const TAB_STYLE =
    "background: none; border: none; border-bottom: 2px solid transparent; color: #a1a1aa; padding: 8px 14px; cursor: pointer; font-size: 13px; font-weight: 600;";
  const INPUT_STYLE =
    "box-sizing: border-box; width: 100%; background: #18181b; border: 1px solid #3f3f46; color: #fafafa; padding: 6px 8px; border-radius: 4px; font-size: 13px;";

  const loadingHtml = `
      <html style="background: #09090b; color: #fafafa; font-family: system-ui, sans-serif; height: 100%; margin: 0;">
        <body style="margin: 0; height: 100vh; display: flex; flex-direction: column; overflow: hidden;">
        <style>
          /* The travel mode switch: a checkbox drawn as a sliding switch. */
          .switch { position: relative; display: inline-block; width: 34px; height: 18px; flex: 0 0 auto; }
          .switch input { position: absolute; opacity: 0; width: 100%; height: 100%; margin: 0; cursor: pointer; }
          .switch span { position: absolute; inset: 0; background: #3f3f46; border-radius: 9px; transition: background 0.15s; pointer-events: none; }
          .switch span::before { content: ''; position: absolute; width: 14px; height: 14px; left: 2px; top: 2px; background: #fafafa; border-radius: 50%; transition: transform 0.15s; }
          .switch input:checked + span { background: #2563eb; }
          .switch input:checked + span::before { transform: translateX(16px); }
          .switch input:focus-visible + span { outline: 2px solid #93c5fd; outline-offset: 2px; }
          .switch input:disabled { cursor: default; }
          .switch input:disabled + span { opacity: 0.5; }
        </style>
        <script>
          // Only one of the Settings panel and the debug log is open at a time; they share the space
          // below the buttons with the QR code.
          function togglePanel(name) {
            const settings = document.getElementById('settings-container');
            const log = document.getElementById('log-container');
            const opening = (name === 'settings' ? settings : log).style.display === 'none';
            settings.style.display = opening && name === 'settings' ? 'block' : 'none';
            log.style.display = opening && name === 'log' ? 'flex' : 'none';
            document.getElementById('settings-button').textContent = settings.style.display === 'none' ? 'Show Settings' : 'Hide Settings';
            document.getElementById('log-button').textContent = log.style.display === 'none' ? 'Show Debug Log' : 'Hide Debug Log';
            showDeviceSetup();
          }

          // The QR code another device scans to open MyTV, from the server's GET /api/https. Asked for
          // again on focus and every half minute, since Caddy may start, or make its certificate,
          // after the window first asks. It shares the space below the buttons with Settings and the
          // log, showing when neither is open, so switching between them never moves the buttons.
          // The notice that the certificate changed (server/caddyRootChange.ts) stays in view above.
          let deviceSetup = null;
          function showDeviceSetup() {
            const panelOpen = document.getElementById('settings-container').style.display !== 'none'
              || document.getElementById('log-container').style.display !== 'none';
            document.getElementById('device-setup').style.display = deviceSetup?.address && !panelOpen ? 'block' : 'none';
            document.getElementById('certificate-changed').style.display = deviceSetup?.changed ? 'block' : 'none';
          }
          async function refreshDeviceSetup() {
            deviceSetup = await mytv.deviceSetup();
            if (deviceSetup?.address) {
              // The SVG is drawn in the main process from the address alone.
              document.getElementById('device-setup-code').innerHTML = deviceSetup.svg;
              document.getElementById('device-setup-address').textContent = deviceSetup.address;
            }
            document.getElementById('device-setup-sha256').textContent = deviceSetup?.sha256 || '';
            document.getElementById('device-setup-fingerprint').style.display = deviceSetup?.sha256 ? 'block' : 'none';
            showDeviceSetup();
          }
          async function acknowledgeCertificate() {
            const button = document.getElementById('certificate-changed-acknowledge');
            const error = document.getElementById('certificate-changed-error');
            button.disabled = true;
            error.textContent = await mytv.acknowledgeCertificate(deviceSetup?.sha256);
            button.disabled = false;
            await refreshDeviceSetup();
          }
          window.addEventListener('focus', refreshDeviceSetup);
          setInterval(refreshDeviceSetup, 30000);

          // Travel mode is read at startup, so the switch saves it and MyTV restarts, after which this
          // page is gone. Only a failure comes back, and then the switch goes back to how it was.
          const TRAVEL_HELP = {
            off: 'Turn on when this computer is away from home. Switching restarts MyTV.',
            on: "Phones and tablets can't connect until it is turned off. Switching restarts MyTV.",
            locked: 'Set by the system environment, so it cannot be changed here.',
          };
          function renderTravelMode(state) {
            const input = document.getElementById('travel-mode-switch');
            const help = document.getElementById('travel-mode-help');
            input.checked = state.on;
            input.disabled = state.locked;
            document.getElementById('travel-mode-state').textContent = state.on ? 'On' : 'Off';
            help.style.color = '#a1a1aa';
            help.textContent = state.locked ? TRAVEL_HELP.locked : TRAVEL_HELP[state.on ? 'on' : 'off'];
            document.getElementById('travel-mode').style.display = 'block';
          }
          async function switchTravelMode(on) {
            const input = document.getElementById('travel-mode-switch');
            const help = document.getElementById('travel-mode-help');
            input.disabled = true;
            help.textContent = 'Restarting MyTV...';
            const error = await mytv.setTravelMode(on);
            if (!error) return;
            renderTravelMode({ on: !on, locked: false });
            help.style.color = '#f87171';
            help.textContent = error;
          }

          // Start at login applies as soon as it is switched, so it is a switch like travel mode
          // rather than a field the Save button writes. Null where it is not offered.
          function renderLoginItem(state) {
            const box = document.getElementById('login-item');
            if (!state) {
              box.style.display = 'none';
              return;
            }
            const input = document.getElementById('login-item-switch');
            const help = document.getElementById('login-item-help');
            input.checked = state.on;
            input.disabled = !state.available;
            help.style.color = '#a1a1aa';
            help.textContent = state.available
              ? 'MyTV starts when you log in to this computer, without opening this window.'
              : state.reason;
            box.style.display = 'block';
          }
          async function loadLoginItem() {
            renderLoginItem(await mytv.loadLoginItem());
          }
          async function switchLoginItem(on) {
            const input = document.getElementById('login-item-switch');
            input.disabled = true;
            const result = await mytv.setLoginItem(on);
            if (result.state) renderLoginItem(result.state);
            else input.disabled = false;
            if (result.error) {
              const help = document.getElementById('login-item-help');
              help.style.color = '#f87171';
              help.textContent = result.error;
            }
          }

          let loadedValues = {};
          let settingsByKey = {};

          // A checkbox that is on unless set to false (defaultOn) is saved empty when on, so the
          // default applies, and as false when off. Any other is saved as true when on.
          function isChecked(setting, value) {
            return setting.defaultOn ? value.trim().toLowerCase() !== 'false' : value === 'true';
          }
          function checkboxValue(setting, checked) {
            if (setting.defaultOn) return checked ? '' : 'false';
            return checked ? 'true' : '';
          }
          let restartNeeded = false;
          let activeTab = 'tmdb';

          // Restart applies only Advanced settings, so it is offered only on that tab.
          function showTab(name) {
            activeTab = name;
            for (const tab of ['tmdb', 'advanced']) {
              document.getElementById('settings-tab-' + tab).style.display = tab === name ? 'block' : 'none';
              const button = document.getElementById('tab-button-' + tab);
              button.style.color = tab === name ? '#fafafa' : '#a1a1aa';
              button.style.borderBottomColor = tab === name ? '#2563eb' : 'transparent';
            }
            document.getElementById('settings-restart').style.display = restartNeeded && name === 'advanced' ? 'inline-block' : 'none';
          }

          const TEST_COLORS = { ok: '#4ade80', rejected: '#f87171', unreachable: '#fbbf24' };

          async function testKey() {
            const input = document.querySelector('[data-setting="TMDB_API_KEY"]');
            const line = document.querySelector('[data-test="TMDB_API_KEY"]');
            line.style.color = '#a1a1aa';
            line.textContent = 'Checking with TMDB...';
            const outcome = await mytv.testTmdbKey(input.value.trim());
            line.style.color = TEST_COLORS[outcome.result];
            line.textContent = outcome.message;
          }

          // Built with textContent rather than markup, because values come from a file the user edits.
          function renderSettings(state) {
            loadedValues = state.values;
            settingsByKey = Object.fromEntries(state.settings.map((setting) => [setting.key, setting]));
            restartNeeded = state.restartNeeded;
            const tabs = {
              tmdb: document.getElementById('settings-tab-tmdb'),
              advanced: document.getElementById('settings-tab-advanced'),
            };
            tabs.tmdb.replaceChildren();
            tabs.advanced.replaceChildren();
            for (const setting of state.settings) {
              const locked = state.locked.includes(setting.key);
              const row = document.createElement('div');
              row.style.marginBottom = '14px';
              const label = document.createElement('label');
              label.style.cssText = 'display: block; font-size: 13px; font-weight: 600; margin-bottom: 4px;';
              let input;
              if (setting.kind === 'checkbox') {
                input = document.createElement('input');
                input.type = 'checkbox';
                input.checked = isChecked(setting, state.values[setting.key] || '');
                input.style.marginRight = '8px';
                label.append(input, setting.label);
                row.append(label);
              } else {
                label.textContent = setting.label;
                input = document.createElement('input');
                input.type = setting.kind === 'secret' ? 'password' : 'text';
                input.value = state.values[setting.key] || '';
                input.placeholder = setting.placeholder || '';
                input.spellcheck = false;
                input.style.cssText = '${INPUT_STYLE}';
                const line = document.createElement('div');
                line.style.cssText = 'display: flex; gap: 8px;';
                line.append(input);
                if (setting.kind === 'secret') {
                  const show = document.createElement('button');
                  show.textContent = 'Show';
                  show.style.cssText = '${BUTTON_STYLE}';
                  show.onclick = () => {
                    input.type = input.type === 'password' ? 'text' : 'password';
                    show.textContent = input.type === 'password' ? 'Show' : 'Hide';
                  };
                  line.append(show);
                }
                if (setting.key === 'TMDB_API_KEY') {
                  const test = document.createElement('button');
                  test.textContent = 'Test';
                  test.style.cssText = '${BUTTON_STYLE}';
                  test.onclick = testKey;
                  line.append(test);
                }
                row.append(label, line);
              }
              input.dataset.setting = setting.key;
              input.dataset.kind = setting.kind;
              input.disabled = locked;
              const help = document.createElement('div');
              help.style.cssText = 'font-size: 12px; color: #a1a1aa; margin-top: 4px;';
              help.textContent = locked ? setting.help + ' Set by the system environment, so it cannot be changed here.' : setting.help;
              const error = document.createElement('div');
              error.dataset.error = setting.key;
              error.style.cssText = 'font-size: 12px; color: #f87171; margin-top: 4px;';
              row.append(help);
              if (setting.link) {
                const link = document.createElement('a');
                link.href = '#';
                link.textContent = setting.link.label;
                link.style.cssText = 'display: inline-block; font-size: 12px; color: #93c5fd; margin-top: 4px;';
                link.onclick = (event) => {
                  event.preventDefault();
                  mytv.openExternalUrl(setting.link.url);
                };
                row.append(link);
              }
              const test = document.createElement('div');
              test.dataset.test = setting.key;
              test.style.cssText = 'font-size: 12px; margin-top: 4px;';
              row.append(test, error);
              tabs[setting.tab].append(row);
            }
            document.getElementById('settings-path').textContent = 'Saved in ' + state.envPath;
            document.getElementById('tmdb-missing').style.display = state.values.TMDB_API_KEY ? 'none' : 'block';
            showTab(activeTab);
          }

          async function saveSettings() {
            const updates = {};
            for (const input of document.querySelectorAll('[data-setting]')) {
              if (input.disabled) continue;
              const setting = settingsByKey[input.dataset.setting];
              const value = setting.kind === 'checkbox' ? checkboxValue(setting, input.checked) : input.value.trim();
              if (value !== (loadedValues[input.dataset.setting] || '')) updates[input.dataset.setting] = value;
            }
            for (const el of document.querySelectorAll('[data-error]')) el.textContent = '';
            const status = document.getElementById('settings-status');
            const result = await mytv.saveSettings(updates);
            if (result.errors) {
              const keys = Object.keys(result.errors);
              for (const [key, message] of Object.entries(result.errors)) {
                const el = document.querySelector('[data-error="' + key + '"]');
                if (el) el.textContent = message;
              }
              // An error may be on the tab not shown; switch to it so the user sees what to fix.
              const first = keys.length && document.querySelector('[data-error="' + keys[0] + '"]');
              if (first && first.closest('#settings-tab-advanced')) showTab('advanced');
              else if (first) showTab('tmdb');
              status.textContent = result.message || 'Nothing saved. Fix the settings marked above.';
              return;
            }
            renderSettings(result.state);
            // Check a newly saved key straight away, since few people will press Test on their own.
            if ('TMDB_API_KEY' in updates && updates.TMDB_API_KEY) testKey();
            if (result.changed === 0) status.textContent = 'No changes to save.';
            else if (result.state.restartNeeded) status.textContent = 'Saved. Restart MyTV to apply the Advanced settings.';
            else status.textContent = 'Saved. Reload any open MyTV page to see the change.';
          }

          window.addEventListener('DOMContentLoaded', async () => {
            const logRoot = document.getElementById('log');
            const heading = document.getElementById('heading');
            const dataFolder = document.getElementById('data-folder');
            const detailLabel = document.getElementById('detail-label');
            const detailLink = document.getElementById('detail-link');
            mytv.onStartupLog((payload) => {
              if (!logRoot || !payload) return;
              const el = document.createElement('div');
              el.textContent = '[' + payload.type + '] ' + payload.message;
              el.style.color = payload.type === 'ERR' ? '#f87171' : payload.type === 'WARN' ? '#fbbf24' : '#fafafa';
              logRoot.appendChild(el);
              logRoot.scrollTop = logRoot.scrollHeight;
            });
            mytv.onStartupState((payload) => {
              if (!payload) return;
              if (heading && payload.heading) heading.textContent = payload.heading;
              if (dataFolder && payload.dataFolder) dataFolder.textContent = payload.dataFolder;
              if (detailLabel && payload.detailLabel) detailLabel.textContent = payload.detailLabel;
              if (detailLink) {
                if (payload.detailUrl) {
                  detailLink.style.display = 'inline';
                  detailLink.textContent = payload.detailUrl;
                  detailLink.onclick = () => mytv.openExternalUrl(payload.detailUrl);
                } else {
                  detailLink.style.display = 'inline';
                  detailLink.textContent = 'Starting server...';
                  detailLink.onclick = null;
                }
              }
              if (payload.detailUrl) refreshDeviceSetup();
            });
            renderTravelMode(await mytv.loadTravelMode());
            mytv.onLoginItemChanged(loadLoginItem);
            await loadLoginItem();
            const state = await mytv.loadSettings();
            renderSettings(state);
            // A first run with no TMDB key opens Settings, since search does not work until it is set.
            if (!state.values.TMDB_API_KEY && !state.locked.includes('TMDB_API_KEY')) togglePanel('settings');
          });
        </script>
        <div style="padding: 28px 20px 16px; text-align: center; flex: 0 0 auto; user-select: none; display: flex; flex-direction: column; justify-content: center; align-items: center;">
          <h2 id="heading" style="margin: 0 0 12px 0; font-size: 24px; font-weight: 600;">MyTV starting...</h2>
          <p style="margin: 0 0 10px 0; font-size: 14px; color: #a1a1aa; line-height: 1.45;">Data folder:<br/><a id="data-folder" href="#" onclick="mytv.openDataDir(); return false;" title="Open data folder" style="color: #93c5fd; text-decoration: underline; cursor: pointer; overflow-wrap: anywhere;">Loading data folder...</a></p>
          <p style="margin: 0 0 14px 0; font-size: 14px; color: #a1a1aa; line-height: 1.45;"><span id="detail-label">Accessible from:</span><br/><a id="detail-link" href="#" style="color: #93c5fd; text-decoration: underline; cursor: pointer;">Starting server...</a></p>
          <div id="certificate-changed" role="alert" style="display: none; margin: 0 0 16px 0; padding: 12px 14px; max-width: 560px; text-align: left; font-size: 12px; line-height: 1.45; color: #fde68a; background: #2a1d05; border: 1px solid #92400e; border-radius: 6px; user-select: text;">
            <div style="font-size: 13px; font-weight: 600; color: #fef3c7; margin-bottom: 4px;">${escapeHtml(messages.certificateChangedTitle)}</div>
            <div style="margin-bottom: 10px;">${escapeHtml(messages.certificateChangedBody)}</div>
            <button id="certificate-changed-acknowledge" onclick="acknowledgeCertificate()" style="${PRIMARY_BUTTON_STYLE}">${escapeHtml(messages.certificateChangedAcknowledge)}</button>
            <span id="certificate-changed-error" style="margin-left: 8px; color: #f87171;"></span>
          </div>
          <div id="travel-mode" style="display: none; margin: 0 0 16px 0; max-width: 520px;">
            <label style="display: inline-flex; align-items: center; gap: 10px; font-size: 14px; cursor: pointer;">
              <span class="switch"><input id="travel-mode-switch" type="checkbox" role="switch" onchange="switchTravelMode(this.checked)" /><span></span></span>
              Travel mode <span id="travel-mode-state" style="color: #a1a1aa;"></span>
            </label>
            <div id="travel-mode-help" style="margin-top: 4px; font-size: 12px; color: #a1a1aa; line-height: 1.45;"></div>
          </div>
          <p id="tmdb-missing" style="display: none; margin: 0 0 14px 0; font-size: 13px; color: #fbbf24;">Add TMDB key to enable searching for shows and movies.</p>
          <div style="display: flex; gap: 10px;">
            <button id="settings-button" onclick="togglePanel('settings')" style="${BUTTON_STYLE}">Show Settings</button>
            <button id="log-button" onclick="togglePanel('log')" style="${BUTTON_STYLE}">Show Debug Log</button>
          </div>
        </div>
        <div id="device-setup" style="display: none; flex: 1 1 auto; min-height: 0; border-top: 1px solid #27272a; overflow: auto; user-select: text;">
          <div style="display: flex; gap: 16px; align-items: center; justify-content: center; text-align: left; max-width: 560px; margin: 0 auto; padding: 20px;">
            <div id="device-setup-code" style="width: 132px; height: 132px; flex: 0 0 auto; border-radius: 6px; overflow: hidden;"></div>
            <div style="font-size: 12px; color: #a1a1aa; line-height: 1.45;">
              <div style="font-size: 13px; font-weight: 600; color: #fafafa; margin-bottom: 2px;">${escapeHtml(messages.deviceSetupTitle)}</div>
              <div>${escapeHtml(messages.deviceSetupScan)}</div>
              <div id="device-setup-address" style="margin-top: 4px; color: #fafafa; font-family: monospace; font-size: 13px; word-break: break-all;"></div>
              <div id="device-setup-fingerprint" style="display: none; margin-top: 8px;">
                Certificate fingerprint for comparison with what the device reports:
                <div id="device-setup-sha256" style="font-family: monospace; font-size: 11px; color: #d4d4d8; word-break: break-all;"></div>
              </div>
            </div>
          </div>
        </div>
        <div id="settings-container" style="display: none; flex: 1 1 auto; min-height: 0; border-top: 1px solid #27272a; overflow: auto; user-select: text;">
          <div style="max-width: 520px; margin: 0 auto; padding: 8px 20px 20px;">
            <div id="login-item" style="display: none; margin: 12px 0 16px 0;">
              <label style="display: inline-flex; align-items: center; gap: 10px; font-size: 13px; font-weight: 600; cursor: pointer;">
                <span class="switch"><input id="login-item-switch" type="checkbox" role="switch" onchange="switchLoginItem(this.checked)" /><span></span></span>
                Start at login
              </label>
              <div id="login-item-help" style="margin-top: 4px; font-size: 12px; color: #a1a1aa; line-height: 1.45;"></div>
            </div>
            <div style="display: flex; gap: 4px; border-bottom: 1px solid #27272a; margin-bottom: 16px;">
              <button id="tab-button-tmdb" onclick="showTab('tmdb')" style="${TAB_STYLE}">TMDB</button>
              <button id="tab-button-advanced" onclick="showTab('advanced')" style="${TAB_STYLE}">Advanced</button>
            </div>
            <div id="settings-tab-tmdb"></div>
            <div id="settings-tab-advanced" style="display: none;"></div>
            <div style="display: flex; gap: 10px; align-items: center; margin-top: 16px;">
              <button id="settings-save" onclick="saveSettings()" style="${PRIMARY_BUTTON_STYLE}">Save</button>
              <button id="settings-restart" onclick="mytv.restartApp()" style="${BUTTON_STYLE} display: none;">Restart MyTV</button>
              <span id="settings-status" style="font-size: 12px; color: #a1a1aa;"></span>
            </div>
            <p id="settings-path" style="margin: 14px 0 0 0; font-size: 11px; color: #71717a; word-break: break-all;"></p>
          </div>
        </div>
        <div id="log-container" style="display: none; flex: 1 1 auto; min-height: 0; border-top: 1px solid #27272a; flex-direction: column; background: #000; user-select: text; overflow: hidden;">
          <div id="log" style="flex: 1 1 auto; min-height: 0; overflow: auto; padding: 10px; font-family: monospace; font-size: 12px; white-space: pre-wrap; text-align: left; box-sizing: border-box;"></div>
        </div>
        </body>
      </html>
    `;
  mainWindow.webContents.once("did-finish-load", () => {
    startupViewReady = true;
    mainWindow?.webContents.send("startup-state", pendingWindowState);
    flushPendingLogs();
  });
  mainWindow.on("close", (event) => {
    if (!usesTray || quitting) return;
    event.preventDefault();
    hideMainWindow();
  });
  // Windows ending the session closes the window too; it must close, or logging off waits on MyTV.
  mainWindow.on("query-session-end", () => {
    quitting = true;
  });
  mainWindow.on("session-end", () => {
    quitting = true;
  });
  mainWindow.on("closed", () => {
    startupViewReady = false;
    pendingStartupLogs = [];
    mainWindow = null;
  });
  mainWindow.loadURL(`data:text/html;charset=utf-8,${encodeURIComponent(loadingHtml)}`);
}

ipcMain.removeHandler?.("unused");
ipcMain.on("open-data-dir", () => {
  if (userDataPath) {
    shell.openPath(userDataPath).catch(() => {});
  }
});
function settingsEnvPath() {
  return path.join(userDataPath, ".env");
}

function settingsState() {
  const values: Record<string, string> = {};
  for (const setting of DESKTOP_SETTINGS) {
    values[setting.key] = savedForRestart[setting.key] ?? process.env[setting.key] ?? "";
  }
  return {
    // Only the plain fields: the validators are functions, which IPC cannot pass.
    settings: DESKTOP_SETTINGS.map(
      ({ key, label, help, kind, tab, placeholder, link, defaultOn }) => ({
        key,
        label,
        help,
        kind,
        tab,
        placeholder,
        link,
        defaultOn,
      }),
    ),
    values,
    locked: DESKTOP_SETTINGS.map((s) => s.key).filter((key) => systemEnvKeys.has(key)),
    restartNeeded: Object.keys(savedForRestart).length > 0,
    envPath: settingsEnvPath(),
  };
}

ipcMain.handle("settings-load", () => settingsState());

ipcMain.handle("settings-save", (_event, raw: unknown) => {
  const current = settingsState().values;
  const updates: Record<string, string> = {};
  for (const [key, value] of Object.entries(raw && typeof raw === "object" ? raw : {})) {
    if (typeof value !== "string" || systemEnvKeys.has(key)) continue;
    if (value !== current[key]) updates[key] = value;
  }
  const errors = validateSettings(updates);
  if (Object.keys(errors).length) return { errors };

  const changed = Object.keys(updates).length;
  if (changed) {
    const error = writeEnvUpdates(updates);
    if (error) return { errors: {}, message: error };
    for (const [key, value] of Object.entries(updates)) {
      const setting = DESKTOP_SETTINGS.find((s) => s.key === key)!;
      if (setting.live) process.env[key] = value;
      else savedForRestart[key] = value;
    }
  }
  return { changed, state: settingsState() };
});

/** Writes `updates` into the data folder's `.env`. Returns why it could not, or null. */
function writeEnvUpdates(updates: Record<string, string>): string | null {
  const envPath = settingsEnvPath();
  try {
    const existing = fs.existsSync(envPath) ? fs.statSync(envPath) : null;
    const text = existing ? fs.readFileSync(envPath, "utf8") : "";
    // Written beside it and moved into place, so a crash or a full disk
    // partway leaves the old file rather than half of the new one. It
    // holds the TMDB key, so it keeps the old file's permissions.
    const written = `${envPath}.tmp`;
    fs.writeFileSync(written, applyEnvUpdates(text, updates), {
      mode: existing ? existing.mode & 0o777 : 0o666,
    });
    fs.renameSync(written, envPath);
  } catch (err: any) {
    return `Could not save ${envPath}: ${err.message}`;
  }
  console.log(`Saved ${Object.keys(updates).join(", ")} to ${envPath}`);
  return null;
}

// Travel mode is read at startup (shared/travelMode.ts), so switching it saves the setting and
// restarts MyTV, from the window's switch or the tray's item. Off is saved as `KEY=`, as the Settings
// panel saves a cleared field, so a value in another `.env` file cannot turn it back on. Returns why
// it could not; on success MyTV is already restarting.
function setTravelMode(on: boolean): string {
  if (systemEnvKeys.has(TRAVEL_MODE_KEY)) {
    return "Travel mode is set by the system environment, so it cannot be changed here.";
  }
  const error = writeEnvUpdates({ [TRAVEL_MODE_KEY]: on ? "true" : "" });
  if (error) return error;
  restartApp();
  return "";
}

ipcMain.handle("travel-mode-load", () => ({
  on: isTravelMode(),
  locked: systemEnvKeys.has(TRAVEL_MODE_KEY),
}));

ipcMain.handle("travel-mode-set", (_event, on: unknown) =>
  typeof on === "boolean" ? setTravelMode(on) : "Must be on or off.",
);

ipcMain.handle("tmdb-test-key", (_event, key: unknown) =>
  testTmdbKey(typeof key === "string" ? key.trim() : ""),
);

ipcMain.on("restart-app", () => restartApp());

function restartApp() {
  // The new instance inherits this process's environment, which by now holds everything loaded from
  // the `.env` files and set by startApp. Put back the environment this instance started with, or the
  // new one would take the old values for system settings and ignore the files just saved.
  for (const key of Object.keys(process.env)) {
    if (!(key in startupEnv)) delete process.env[key];
  }
  Object.assign(process.env, startupEnv);
  // The new instance waits for this one to release its ports. The AppImage runs from a mount that
  // goes away on exit, so it is relaunched from the file the user started.
  process.env.MYTV_RELAUNCHED = "1";
  // A restart from the tray while the window is hidden (switching travel mode) leaves it hidden.
  if (usesTray && mainWindow && !mainWindow.isDestroyed() && !mainWindow.isVisible()) {
    process.env.MYTV_START_HIDDEN = "1";
  }
  const launchedFile = portableFolder() ? process.env.APPIMAGE : undefined;
  // Without the login argument: a restart after a start at login is not one.
  const args = process.argv.slice(1).filter((arg) => arg !== LOGIN_ARGUMENT);
  app.relaunch(launchedFile ? { execPath: launchedFile, args } : { args });
  // app.exit skips the normal quit, and Windows would otherwise leave this instance's icon in the
  // tray until the pointer passes over it.
  tray?.destroy();
  app.exit(0);
}

// What the window shows for setting up another device: the server's `GET /api/https`, asked over
// loopback like any other client, with the QR code drawn here. Null until the server has started;
// `address` is null when it gives no address for the Flutter build.
ipcMain.handle("device-setup", async () => {
  if (!serverStarted || currentPort === null) return null;
  try {
    const response = await fetch(`http://127.0.0.1:${currentPort}/api/https`, {
      headers: { [protocol.header]: String(protocol.version) },
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) return null;
    const info = (await response.json()) as HttpsInfo;
    return {
      address: info.flutterWebAddress,
      svg: info.flutterWebAddress ? qrCodeSvg(info.flutterWebAddress) : null,
      sha256: info.certificate?.sha256 ?? null,
      changed: info.certificate?.changed ?? false,
    };
  } catch {
    return null;
  }
});

// The window's Dismiss (server/caddyRootChange.ts), for the certificate it showed.
// Answers what to show beside the button: nothing, or why it did not work.
ipcMain.handle("acknowledge-certificate", async (_event, sha256: unknown) => {
  if (typeof sha256 !== "string" || currentPort === null) return "";
  try {
    const response = await fetch(
      `http://127.0.0.1:${currentPort}/api/https/acknowledge-certificate`,
      {
        method: "POST",
        headers: {
          "content-type": "application/json",
          [protocol.header]: String(protocol.version),
        },
        body: JSON.stringify({ sha256 }),
        signal: AbortSignal.timeout(10_000),
      },
    );
    if (response.ok) return "";
    return ((await response.json()) as { error?: string }).error ?? "The server refused it.";
  } catch {
    return "The server did not answer. Try again.";
  }
});

ipcMain.on("open-external-url", (_event, url: string) => {
  if (typeof url === "string" && url.startsWith("http")) {
    shell.openExternal(url).catch(() => {});
  }
});

/**
 * The folder whose `mytv-data` holds a portable build's data, or null for an installed app. The
 * Windows zip and the Linux AppImage are both portable: each keeps its data beside itself, so it
 * moves with the folder and never mixes with an installed app's data.
 * - The Windows zip is the same program as the installed one. The installer always puts its
 *   uninstaller beside MyTV.exe, so a packaged MyTV.exe without one came from the zip.
 * - The zip holds the program in a `mytv-bin` folder (scripts/pack.js), and the data goes beside
 *   that folder, so an upgrade deletes `mytv-bin` and unpacks the new one without touching the data
 *   or leaving the old version's files behind. A MyTV.exe taken out of `mytv-bin` keeps its data
 *   beside itself.
 * - The AppImage runtime names the file in APPIMAGE and its mount in APPDIR. Programs it starts
 *   inherit both (an editor shipped as an AppImage passes them to a terminal), so APPIMAGE counts
 *   only when this process runs from that mount, or the `.deb` started from such a terminal would
 *   keep its data next to another program.
 * - PORTABLE_EXECUTABLE_DIR names the folder outright. Nothing sets it in a release any more; it
 *   keeps a packaged app started for a check away from the real data (docs/agent-profile.md).
 */
function portableFolder(): string | null {
  if (process.env.PORTABLE_EXECUTABLE_DIR) return process.env.PORTABLE_EXECUTABLE_DIR;
  if (process.platform === "win32" && app.isPackaged) {
    const folder = path.dirname(process.execPath);
    if (fs.existsSync(path.join(folder, WINDOWS_UNINSTALLER))) return null;
    return path.basename(folder).toLowerCase() === PORTABLE_PROGRAM_FOLDER
      ? path.dirname(folder)
      : folder;
  }
  const { APPIMAGE, APPDIR } = process.env;
  if (APPIMAGE && APPDIR && process.execPath.startsWith(APPDIR + path.sep)) {
    return path.dirname(APPIMAGE);
  }
  return null;
}

/** The shortcut beside the Windows zip's `mytv-bin` (electron/portableShortcut.ts). */
function writePortableShortcut() {
  if (process.platform !== "win32" || !app.isPackaged) return;
  const repair = repairPortableShortcut(process.execPath, portableFolder(), {
    exists: fs.existsSync,
    read: (file) => {
      try {
        return shell.readShortcutLink(file).target;
      } catch {
        return null;
      }
    },
    write: (file, target, replace) =>
      shell.writeShortcutLink(file, replace ? "replace" : "create", {
        target,
        cwd: path.dirname(target),
        icon: target,
        iconIndex: 0,
        description: "MyTV",
      }),
  });
  if (repair?.result === "written") console.log(`Wrote ${repair.file}`);
  if (repair?.result === "failed") console.error(`Could not write ${repair.file}`);
}

// What electron-builder's installer names its uninstaller ("Uninstall ${productName}.exe").
const WINDOWS_UNINSTALLER = "Uninstall MyTV.exe";

/**
 * Whether this is the Windows zip run from inside the zip. Opening MyTV.exe in a zip, in Explorer
 * or 7-Zip, runs it from a copy in the temporary folder, which would then hold its data and could
 * be cleared at any time. Both paths are resolved, because TEMP may give a short (8.3) name.
 */
function runningFromZip(): boolean {
  if (process.platform !== "win32" || !app.isPackaged) return false;
  try {
    const temp = fs.realpathSync.native(os.tmpdir()).toLowerCase() + path.sep;
    return fs.realpathSync.native(process.execPath).toLowerCase().startsWith(temp);
  } catch {
    return false;
  }
}

async function startApp() {
  try {
    if (runningFromZip()) {
      dialog.showErrorBox(
        "MyTV cannot run from inside the zip file",
        "Extract the contents of the zip to a folder, then run MyTV.exe from there.",
      );
      app.exit(0);
      return;
    }
    process.env.NODE_ENV = app.isPackaged ? "production" : process.env.NODE_ENV || "development";
    process.env.MYTV_ELECTRON_RUNTIME = app.isPackaged ? "packaged" : "development";
    process.env.APP_ROOT_PATH = path.resolve(__dirname, "..");

    userDataPath = app.getPath("userData");
    const portableDir = portableFolder();
    if (portableDir) {
      userDataPath = path.join(portableDir, "mytv-data");
      app.setPath("userData", userDataPath);
    }
    try {
      fs.mkdirSync(userDataPath, { recursive: true });
      fs.accessSync(userDataPath, fs.constants.W_OK);
    } catch (err: any) {
      // Without this a folder MyTV cannot write to failed later, as a database error naming no
      // folder. The data never falls back to the installed app's folder.
      throw new Error(
        portableDir
          ? `MyTV keeps its data in ${userDataPath} and cannot write there. Move MyTV to a folder you can write to.`
          : `MyTV cannot write to its data folder, ${userDataPath}: ${err.message}`,
      );
    }

    const envPaths = [
      path.join(userDataPath, ".env"),
      portableDir ? path.join(portableDir, ".env") : null,
      path.join(process.cwd(), ".env"),
    ].filter((value): value is string => Boolean(value));

    for (const envPath of envPaths) {
      if (!fs.existsSync(envPath)) continue;
      dotenv.config({ path: envPath, override: false, quiet: true });
      console.log(`Loaded config from ${envPath}`);
    }

    process.env.DB_NAME = process.env.DB_NAME || path.join(userDataPath, "mytv.db");
    process.env.CACHE_DIR = process.env.CACHE_DIR || path.join(userDataPath, "cache");
    // The packaged app runs the Caddy in its resources (server/bundledCaddy.ts), so a household gets
    // HTTPS with nothing to set up. A run from the repository does not, as `npm run dev` does not:
    // starting Caddy opens ports to the network and creates a certificate authority, which nobody
    // should get unasked. A MYTV_CADDY from the system environment or a `.env` wins.
    if (app.isPackaged && !process.env.MYTV_CADDY) {
      const executable = process.platform === "win32" ? "caddy.exe" : "caddy";
      process.env.MYTV_CADDY = path.join(process.resourcesPath, "caddy", executable);
    }

    let instanceClaim = await claimInstanceOwnership();
    // After Restart, the previous instance may not have released its ports yet.
    const relaunched = process.env.MYTV_RELAUNCHED === "1";
    delete process.env.MYTV_RELAUNCHED;
    for (let attempt = 0; relaunched && !instanceClaim.owned && attempt < 20; attempt++) {
      await new Promise((resolve) => setTimeout(resolve, 250));
      instanceClaim = await claimInstanceOwnership();
    }
    if (!instanceClaim.owned) {
      dialog.showErrorBox(
        instanceClaim.heldByMyTv ? "MyTV Is Already Running" : "MyTV Cannot Start",
        instanceClaim.heldByMyTv
          ? `${conflictMessage(instanceClaim)} Its window has been brought to the front if it has one.`
          : conflictMessage(instanceClaim),
      );
      app.exit(0);
      return;
    }
    releaseInstance = instanceClaim.release;

    await app.whenReady();
    createWindow();
    if (usesTray) createTray();
    if (usesTray && startHidden) {
      // Hidden before the restart, so the notice that it is still running was already given. A start
      // at login has not shown it, so the first close of the window still says where MyTV went.
      if (restartedHidden) hideNoticeShown = true;
      if (process.platform === "darwin") app.dock?.hide();
    }
    // The zip's folder or the Mac app may have moved since start at login was turned on.
    if (loginItemOffered && repairLoginItem(loginItemContext())) {
      console.log(`Start at login now runs ${process.execPath}`);
      updateTray();
    }
    writePortableShortcut();

    try {
      const PORT = await getPort();
      currentPort = PORT;
      process.env.PORT = PORT.toString();
      console.log("Starting server on port:", PORT);
      // The server is loaded only here, after DB_NAME and the `.env` files are settled, because its
      // modules open the database as they load. A static import of anything under server/ (even a
      // helper that reaches db.ts through its imports) runs before startApp, and opened `mytv.db` in
      // whatever folder the app was started from instead of the data folder.
      await import("../server");
      serverStarted = true;
      // In travel mode the network name answers nothing, so the window gives the address that
      // works.
      const travelMode = isTravelMode();
      accessUrl = travelMode ? `http://localhost:${PORT}` : `http://${getMdnsHost()}:${PORT}`;
      sendWindowState({
        heading: "MyTV running",
        dataFolder: userDataPath,
        detailLabel: travelMode ? "This computer only (travel mode):" : "Accessible from:",
        detailUrl: accessUrl,
      });
      updateTray();
    } catch (err: any) {
      console.error(err);
      dialog.showErrorBox("MyTV could not start", err.message);
      app.quit();
    }
  } catch (err: any) {
    dialog.showErrorBox("App Start Error", err.message);
    // Previously this left the Electron main process running with no
    // window and no server — Task Manager would show a zombie. Quit
    // explicitly so the user gets a single clear failure rather than
    // an error dialog and a process they have to kill manually.
    app.quit();
  }
}

startApp();

// Every way of quitting passes here (the tray's Quit, Cmd+Q, the system logging off), so the window
// then closes instead of hiding.
app.on("before-quit", () => {
  quitting = true;
});

// Opening MyTV on macOS while it runs (from Finder, Launchpad or Spotlight) activates the running
// app rather than starting another, so it shows the hidden window as a second start does elsewhere.
app.on("activate", focusMainWindow);

app.on("will-quit", () => {
  tray?.destroy();
});

// --- 4. EXPLICIT SHUTDOWN ---
// The server stops when the window closes for real: on quitting, or on Linux, which has no tray.
app.on("window-all-closed", () => {
  releaseInstance();
  app.quit();
});
