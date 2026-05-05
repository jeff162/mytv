import { app, BrowserWindow, shell, dialog, Menu, ipcMain } from 'electron';
import path from 'path';
import net from 'net';
import { fileURLToPath } from 'url';
import fs from 'fs';
import { createRequire } from 'module';

const require = createRequire(import.meta.url);
const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

// --- 1. SINGLE INSTANCE LOCK ---
// Prevents multiple instances from accessing the same SQLite database
const gotTheLock = app.requestSingleInstanceLock();

if (!gotTheLock) {
  app.quit();
} else {
  app.on('second-instance', () => {
    if (mainWindow) {
      if (mainWindow.isMinimized()) mainWindow.restore();
      mainWindow.focus();
    }
  });

  let userDataPath = '';
  let mainWindow: BrowserWindow | null = null;

  // Override console to capture startup logs
  const oldLog = console.log;
  const oldError = console.error;
  const oldWarn = console.warn;

  function stripAnsi(text: string) {
    return text.replace(/\x1b\[[0-9;]*m/g, '');
  }

  function logToWindow(msg: string, type: string) {
    const t = stripAnsi(msg);
    if (userDataPath) {
      try {
        fs.appendFileSync(path.join(userDataPath, 'debug.log'), `[${new Date().toISOString()}] [${type}] ${t}\n`);
      } catch (e) {}
    }
    if (mainWindow && !mainWindow.isDestroyed()) {
      mainWindow.webContents.executeJavaScript(`
        var d = document.getElementById('log');
        if (d) {
          var el = document.createElement('div');
          el.textContent = ` + JSON.stringify(`[${type}] ${t}`) + `;
          el.style.color = ` + JSON.stringify(type === 'ERR' ? '#f87171' : type === 'WARN' ? '#fbbf24' : '#fafafa') + `;
          d.appendChild(el);
          d.scrollTop = d.scrollHeight;
        }
      `).catch(()=>{});
    }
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
    const preferredPort = process.env.PORT ? parseInt(process.env.PORT, 10) : 3000;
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
    mainWindow = new BrowserWindow({
      width: 700,
      height: 500,
      title: 'MyTV Server',
      webPreferences: {
        nodeIntegration: true,
        contextIsolation: false,
      },
      resizable: true,
      autoHideMenuBar: true,
    });

    const template: any[] = [{ label: 'Edit', submenu: [{ role: 'undo' }, { role: 'redo' }, { type: 'separator' }, { role: 'cut' }, { role: 'copy' }, { role: 'paste' }, { role: 'selectAll' }] }];
    Menu.setApplicationMenu(Menu.buildFromTemplate(template));

    // --- 3. USER-SELECTABLE UI ---
    // Added 'user-select: text' to the log container for easier troubleshooting
    const loadingHtml = `
      <html style="background: #09090b; color: #fafafa; font-family: system-ui, sans-serif; display: flex; flex-direction: column; height: 100vh; overflow: hidden; margin: 0;">
        <div style="padding: 40px 20px 20px; text-align: center; flex-shrink: 0; user-select: none; display: flex; flex-direction: column; justify-content: center; align-items: center;">
          <h2 style="margin: 0 0 15px 0; font-size: 24px; font-weight: 600;">Starting MyTV...</h2>
          <div id="actions" style="margin-bottom: 20px; display: flex; gap: 10px; justify-content: center;"></div>
          <p style="margin: 0 0 20px 0; font-size: 14px; color: #a1a1aa; line-height: 1.5;">Minimize this window to leave the server running.<br/>Close this window to shut the server down.</p>
          <div style="display: flex; gap: 10px;">
            <button onclick="require('electron').ipcRenderer.send('open-data-dir')" style="background: #18181b; border: 1px solid #27272a; color: #a1a1aa; padding: 6px 12px; border-radius: 4px; cursor: pointer; font-size: 12px;">Open Data Directory</button>
            <button onclick="var l = document.getElementById('log-container'); l.style.display = l.style.display === 'none' ? 'flex' : 'none'; this.innerText = l.style.display === 'none' ? 'Show Debug Log' : 'Hide Debug Log'" style="background: #18181b; border: 1px solid #27272a; color: #a1a1aa; padding: 6px 12px; border-radius: 4px; cursor: pointer; font-size: 12px;">Show Debug Log</button>
          </div>
        </div>
        <div id="log-container" style="display: none; flex: 1; min-height: 0; border-top: 1px solid #27272a; flex-direction: column; background: #000; user-select: text;">
          <div id="log" style="flex: 1; overflow: auto; padding: 10px; font-family: monospace; font-size: 12px; white-space: pre-wrap; text-align: left;"></div>
        </div>
      </html>
    `;
    mainWindow.loadURL(`data:text/html;charset=utf-8,${encodeURIComponent(loadingHtml)}`);
  }

  async function startApp() {
    try {
      await app.whenReady();
      // (User data path and .env loading logic remains the same...)
      userDataPath = app.getPath('userData');
      if (process.env.PORTABLE_EXECUTABLE_DIR) {
        userDataPath = path.join(process.env.PORTABLE_EXECUTABLE_DIR, 'mytv-data');
        app.setPath('userData', userDataPath);
      }
      if (!fs.existsSync(userDataPath)) fs.mkdirSync(userDataPath, { recursive: true });

      createWindow();

      try {
        const PORT = await getPort();
        process.env.PORT = PORT.toString();
        console.log("Starting server on port:", PORT);
        await import('../server');
        // (UI Update logic...)
      } catch (err: any) {
        console.error(err);
        dialog.showErrorBox('Port Conflict', err.message);
        app.quit();
      }
    } catch (err: any) {
      dialog.showErrorBox('App Start Error', err.message);
    }
  }

  startApp();

  // --- 4. EXPLICIT SHUTDOWN ---
  // Ensures the server stops when the UI is closed
  app.on('window-all-closed', () => {
    app.quit();
  });
}