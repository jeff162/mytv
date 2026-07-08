/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { app, BrowserWindow, shell, dialog, Menu, ipcMain } from 'electron';
import crypto from 'crypto';
import path from 'path';
import net from 'net';
import { fileURLToPath } from 'url';
import fs from 'fs';
import { createRequire } from 'module';
import dotenv from 'dotenv';
import { getLocalIp } from '../server/mdns';

const require = createRequire(import.meta.url);
const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

let userDataPath = '';
let mainWindow: BrowserWindow | null = null;
let startupViewReady = false;
let pendingStartupLogs: Array<{ message: string; type: string }> = [];
let currentPort: number | null = null;
let coordinatorServers: net.Server[] = [];
let pendingWindowState: {
  heading?: string;
  subtitle?: string;
  detailLabel?: string;
  detailUrl?: string | null;
} = {
  heading: 'MyTV starting...',
  subtitle: 'MyTV running in:<br/><span style="color: #fafafa;">Loading data directory...</span>',
  detailLabel: 'Accessible from:',
  detailUrl: null,
};

function getMdnsHost() {
  return `${process.env.MDNS_NAME || 'mytv'}.local`;
}

function getPreferredPort() {
  return process.env.PORT ? parseInt(process.env.PORT, 10) : 3000;
}

function focusMainWindow() {
  if (!mainWindow || mainWindow.isDestroyed()) {
    return;
  }
  if (mainWindow.isMinimized()) {
    mainWindow.restore();
  }
  mainWindow.show();
  mainWindow.focus();
}

function getDbIdentity() {
  return path.resolve(process.env.DB_NAME || path.join(userDataPath, 'mytv.db'));
}

function getIdentityClaims() {
  const noAuth = process.env.AUTHORIZATION_REQUIRED !== 'true';
  const claims: Array<{ kind: string; key: string; label: string }> = [
    {
      kind: 'db',
      key: getDbIdentity().toLowerCase(),
      label: `database ${getDbIdentity()}`,
    },
    {
      kind: 'port',
      key: String(getPreferredPort()),
      label: `port ${getPreferredPort()}`,
    },
  ];

  if (noAuth) {
    claims.push({
      kind: 'mdns',
      key: getMdnsHost().toLowerCase(),
      label: `mDNS name ${getMdnsHost()}`,
    });
  }

  return claims;
}

function getCoordinatorPort(kind: string, key: string) {
  const hash = crypto.createHash('sha256').update(`${kind}:${key}`).digest();
  const spread = hash.readUInt16BE(0);
  return 42000 + (spread % 20000);
}

async function notifyExistingInstance(port: number) {
  await new Promise<void>((resolve) => {
    const client = net.createConnection({ port, host: '127.0.0.1' }, () => {
      client.write('focus');
      client.end();
      resolve();
    });
    client.on('error', () => resolve());
    client.on('close', () => resolve());
  });
}

async function claimCoordinator(kind: string, key: string) {
  const coordinatorPort = getCoordinatorPort(kind, key);
  const server = net.createServer((socket) => {
    socket.on('data', () => {
      focusMainWindow();
    });
  });

  return await new Promise<{ owned: true; port: number; server: net.Server | null } | { owned: false; port: number }>((resolve, reject) => {
    server.once('error', async (err: any) => {
      if (err.code === 'EADDRINUSE') {
        await notifyExistingInstance(coordinatorPort);
        resolve({ owned: false, port: coordinatorPort });
        return;
      }
      if (err.code === 'EACCES') {
        // Windows reserves chunks of high dynamic ports for Hyper-V,
        // WSL, and Docker Desktop. The hash-derived coordinator port
        // can land in one of those ranges, in which case binding
        // fails with EACCES and there's no real recovery for *this*
        // claim's coordination slot. Proceed without coordination
        // here — duplicate-instance detection on the actual server
        // port (`getPort()`) is the real safety net, and the only
        // thing lost is the "another instance is already running,
        // bring its window to the front" affordance for this claim.
        console.warn(
          `[electron] Coordinator port ${coordinatorPort} bind refused (EACCES) — probably a Windows reserved port range. ` +
          `Proceeding without single-instance coordination for claim "${kind}".`,
        );
        resolve({ owned: true, port: coordinatorPort, server: null });
        return;
      }
      reject(err);
    });
    server.once('listening', () => {
      resolve({ owned: true, port: coordinatorPort, server });
    });
    server.listen(coordinatorPort, '127.0.0.1');
  });
}

async function claimInstanceOwnership() {
  const claims = getIdentityClaims();
  const acquired: net.Server[] = [];

  for (const claim of claims) {
    const result = await claimCoordinator(claim.kind, claim.key);
    if (!result.owned) {
      for (const server of acquired) {
        server.close();
      }
      return { owned: false as const, conflict: claim.label };
    }
    // `server` may be null when the coordinator port couldn't be
    // claimed but we chose to proceed anyway (see the EACCES path
    // in claimCoordinator). Filter those out — nothing to close on
    // shutdown for that claim.
    if (result.server) acquired.push(result.server);
  }

  coordinatorServers = acquired;
  return { owned: true as const };
}

// Override console to capture startup logs
const oldLog = console.log;
const oldError = console.error;
const oldWarn = console.warn;

function stripAnsi(text: string) {
  return text.replace(/\x1b\[[0-9;]*m/g, '');
}

function appendLogToWindow(message: string, type: string) {
  if (!mainWindow || mainWindow.isDestroyed()) {
    return;
  }
  mainWindow.webContents.send('startup-log', { message, type });
}

function sendWindowState(payload: {
  heading?: string;
  subtitle?: string;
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
  mainWindow.webContents.send('startup-state', payload);
}

function flushPendingLogs() {
  if (!startupViewReady || !mainWindow || mainWindow.isDestroyed() || pendingStartupLogs.length === 0) {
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
      fs.appendFileSync(path.join(userDataPath, 'debug.log'), `[${new Date().toISOString()}] [${type}] ${t}\n`);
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

console.log = function(...args) {
  const msg = args.map(a => typeof a === 'object' ? JSON.stringify(a) : String(a)).join(' ');
  logToWindow(msg, 'LOG');
  oldLog.apply(console, args);
};
console.error = function(...args) {
  const msg = args.map(a => typeof a === 'object' ? (a instanceof Error ? (a.stack || String(a)) : JSON.stringify(a)) : String(a)).join(' ');
  logToWindow(msg, 'ERR');
  oldError.apply(console, args);
};

// --- 2. FIXED PORT CHECK ---
// Strictly uses the configured port to avoid database cross-talk
async function getPort(): Promise<number> {
  const preferredPort = getPreferredPort();
  return new Promise((resolve, reject) => {
    const server = net.createServer();
    server.once('error', (err: any) => {
      if (err.code === 'EADDRINUSE') {
        reject(new Error(`Port ${preferredPort} is already in use by another application.`));
      } else {
        reject(err);
      }
    });
    server.once('listening', () => {
      server.close(() => resolve(preferredPort));
    });
    server.listen(preferredPort, '127.0.0.1');
  });
}

function createWindow() {
  startupViewReady = false;
  pendingStartupLogs = [];

  // Linux X11 / Wayland reads the window icon from BrowserWindow's
  // `icon` option; without it the title bar and taskbar show the
  // default placeholder. Windows and macOS get the icon from the
  // packaged .exe / .app metadata, so this option is effectively a
  // no-op for them — but it's still safe to set unconditionally.
  // Path resolves both in dev (__dirname = repo/dist-electron, so
  // `../build/icon.png` reaches the repo's build dir) and in a
  // packaged app where `build/icon.png` is bundled alongside the
  // main script inside asar (see `build.files` in package.json).
  const iconPath = path.join(__dirname, '..', 'build', 'icon.png');

  mainWindow = new BrowserWindow({
    width: 700,
    height: 500,
    title: 'MyTV Server',
    icon: fs.existsSync(iconPath) ? iconPath : undefined,
    webPreferences: {
      nodeIntegration: true,
      contextIsolation: false,
    },
    resizable: true,
    autoHideMenuBar: true,
  });

  const template: any[] = [{ label: 'Edit', submenu: [{ role: 'undo' }, { role: 'redo' }, { type: 'separator' }, { role: 'cut' }, { role: 'copy' }, { role: 'paste' }, { role: 'selectAll' }] }];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));

  const logContextMenu = Menu.buildFromTemplate([
    { role: 'copy' },
    { role: 'selectAll' },
  ]);

  mainWindow.webContents.on('context-menu', () => {
    logContextMenu.popup({ window: mainWindow ?? undefined });
  });

    // --- 3. USER-SELECTABLE UI ---
    // Added 'user-select: text' to the log container for easier troubleshooting
  const loadingHtml = `
      <html style="background: #09090b; color: #fafafa; font-family: system-ui, sans-serif; height: 100%; margin: 0;">
        <body style="margin: 0; height: 100vh; display: flex; flex-direction: column; overflow: hidden;">
        <script>
          const { ipcRenderer } = require('electron');
          window.addEventListener('DOMContentLoaded', () => {
            const logRoot = document.getElementById('log');
            const heading = document.getElementById('heading');
            const subtitle = document.getElementById('subtitle');
            const detailLabel = document.getElementById('detail-label');
            const detailLink = document.getElementById('detail-link');
            ipcRenderer.on('startup-log', (_event, payload) => {
              if (!logRoot || !payload) return;
              const el = document.createElement('div');
              el.textContent = '[' + payload.type + '] ' + payload.message;
              el.style.color = payload.type === 'ERR' ? '#f87171' : payload.type === 'WARN' ? '#fbbf24' : '#fafafa';
              logRoot.appendChild(el);
              logRoot.scrollTop = logRoot.scrollHeight;
            });
            ipcRenderer.on('startup-state', (_event, payload) => {
              if (!payload) return;
              if (heading && payload.heading) heading.textContent = payload.heading;
              if (subtitle && payload.subtitle) subtitle.innerHTML = payload.subtitle;
              if (detailLabel && payload.detailLabel) detailLabel.textContent = payload.detailLabel;
              if (detailLink) {
                if (payload.detailUrl) {
                  detailLink.style.display = 'inline';
                  detailLink.textContent = payload.detailUrl;
                  detailLink.onclick = () => ipcRenderer.send('open-external-url', payload.detailUrl);
                } else {
                  detailLink.style.display = 'inline';
                  detailLink.textContent = 'Starting server...';
                  detailLink.onclick = null;
                }
              }
            });
          });
        </script>
        <div style="padding: 28px 20px 16px; text-align: center; flex: 0 0 auto; user-select: none; display: flex; flex-direction: column; justify-content: center; align-items: center;">
          <h2 id="heading" style="margin: 0 0 12px 0; font-size: 24px; font-weight: 600;">MyTV starting...</h2>
          <p id="subtitle" style="margin: 0 0 10px 0; font-size: 14px; color: #a1a1aa; line-height: 1.45;">MyTV running in:<br/><span style="color: #fafafa;">Loading data directory...</span></p>
          <p style="margin: 0 0 14px 0; font-size: 14px; color: #a1a1aa; line-height: 1.45;"><span id="detail-label">Accessible from:</span><br/><a id="detail-link" href="#" style="color: #93c5fd; text-decoration: underline; cursor: pointer;">Starting server...</a></p>
          <div style="display: flex; gap: 10px;">
            <button onclick="require('electron').ipcRenderer.send('open-data-dir')" style="background: #18181b; border: 1px solid #27272a; color: #a1a1aa; padding: 6px 12px; border-radius: 4px; cursor: pointer; font-size: 12px;">Open Data Directory</button>
            <button onclick="var l = document.getElementById('log-container'); l.style.display = l.style.display === 'none' ? 'flex' : 'none'; this.innerText = l.style.display === 'none' ? 'Show Debug Log' : 'Hide Debug Log'" style="background: #18181b; border: 1px solid #27272a; color: #a1a1aa; padding: 6px 12px; border-radius: 4px; cursor: pointer; font-size: 12px;">Show Debug Log</button>
          </div>
        </div>
        <div id="log-container" style="display: none; flex: 1 1 auto; min-height: 0; border-top: 1px solid #27272a; flex-direction: column; background: #000; user-select: text; overflow: hidden;">
          <div id="log" style="flex: 1 1 auto; min-height: 0; overflow: auto; padding: 10px; font-family: monospace; font-size: 12px; white-space: pre-wrap; text-align: left; box-sizing: border-box;"></div>
        </div>
        </body>
      </html>
    `;
  mainWindow.webContents.once('did-finish-load', () => {
    startupViewReady = true;
    mainWindow?.webContents.send('startup-state', pendingWindowState);
    flushPendingLogs();
  });
  mainWindow.on('closed', () => {
    startupViewReady = false;
    pendingStartupLogs = [];
    mainWindow = null;
  });
  mainWindow.loadURL(`data:text/html;charset=utf-8,${encodeURIComponent(loadingHtml)}`);
}

ipcMain.removeHandler?.('unused');
ipcMain.on('open-data-dir', () => {
  if (userDataPath) {
    shell.openPath(userDataPath).catch(() => {});
  }
});
ipcMain.on('open-external-url', (_event, url: string) => {
  if (typeof url === 'string' && url.startsWith('http')) {
    shell.openExternal(url).catch(() => {});
  }
});

async function startApp() {
  try {
    process.env.NODE_ENV = app.isPackaged ? 'production' : (process.env.NODE_ENV || 'development');
    process.env.MYTV_ELECTRON_RUNTIME = app.isPackaged ? 'packaged' : 'development';
    process.env.APP_ROOT_PATH = path.resolve(__dirname, '..');

    userDataPath = app.getPath('userData');
    if (process.env.PORTABLE_EXECUTABLE_DIR) {
      userDataPath = path.join(process.env.PORTABLE_EXECUTABLE_DIR, 'mytv-data');
      app.setPath('userData', userDataPath);
    }
    if (!fs.existsSync(userDataPath)) fs.mkdirSync(userDataPath, { recursive: true });

    const envPaths = [
      path.join(userDataPath, '.env'),
      process.env.PORTABLE_EXECUTABLE_DIR ? path.join(process.env.PORTABLE_EXECUTABLE_DIR, '.env') : null,
      path.join(process.cwd(), '.env'),
    ].filter((value): value is string => Boolean(value));

    for (const envPath of envPaths) {
      if (!fs.existsSync(envPath)) continue;
      dotenv.config({ path: envPath, override: false });
      console.log(`Loaded config from ${envPath}`);
    }

    // Desktop builds default to no-auth (single-user household / personal use).
    // Override AUTHORIZATION_REQUIRED in the env file for multi-tenant deployments.
    process.env.AUTHORIZATION_REQUIRED = process.env.AUTHORIZATION_REQUIRED || 'false';
    process.env.DB_NAME = process.env.DB_NAME || path.join(userDataPath, 'mytv.db');
    process.env.CACHE_DIR = process.env.CACHE_DIR || path.join(userDataPath, 'cache');

    const instanceClaim = await claimInstanceOwnership();
    if (!instanceClaim.owned) {
      dialog.showErrorBox(
        'MyTV Is Already Running',
        `Another MyTV instance is already using ${instanceClaim.conflict}. Its window has been brought to the front if possible.`
      );
      app.exit(0);
      return;
    }

    await app.whenReady();
    createWindow();

    try {
      const PORT = await getPort();
      currentPort = PORT;
      process.env.PORT = PORT.toString();
      console.log("Starting server on port:", PORT);
      await import('../server');
      const browserUrl = `http://localhost:${PORT}`;
      const ipUrl = `http://${getLocalIp()}:${PORT}`;
      const mdnsUrl = process.env.AUTHORIZATION_REQUIRED !== 'true' ? `http://${getMdnsHost()}:${PORT}` : null;
    sendWindowState({
      heading: 'MyTV running',
      subtitle: `MyTV running in:<br/><span style="color: #fafafa;">${userDataPath}</span>`,
      detailLabel: 'Accessible from:',
      detailUrl: mdnsUrl || browserUrl,
    });
    } catch (err: any) {
      console.error(err);
      dialog.showErrorBox('Port Conflict', err.message);
      app.quit();
    }
  } catch (err: any) {
    dialog.showErrorBox('App Start Error', err.message);
    // Previously this left the Electron main process running with no
    // window and no server — Task Manager would show a zombie. Quit
    // explicitly so the user gets a single clear failure rather than
    // an error dialog and a process they have to kill manually.
    app.quit();
  }
}

startApp();

// --- 4. EXPLICIT SHUTDOWN ---
// Ensures the server stops when the UI is closed
app.on('window-all-closed', () => {
  for (const server of coordinatorServers) {
    server.close();
  }
  coordinatorServers = [];
  app.quit();
});
