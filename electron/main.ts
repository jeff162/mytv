import { app, BrowserWindow, shell } from 'electron';
import path from 'path';
import net from 'net';

// Find an open port dynamically
function getAvailablePort(): Promise<number> {
  return new Promise((resolve) => {
    const server = net.createServer();
    server.unref();
    server.on('error', () => resolve(3000));
    server.listen(0, () => {
      const addr = server.address();
      const port = typeof addr === 'string' ? 3000 : addr?.port || 3000;
      server.close(() => resolve(port));
    });
  });
}

// Define the user data path for SQLite and Cache
const userDataPath = app.getPath('userData');
process.env.DB_NAME = path.join(userDataPath, 'mytv.db');
process.env.CACHE_DIR = path.join(userDataPath, 'cache');
process.env.LOCAL_DB_MODE = 'true';
process.env.NODE_ENV = 'production';
process.env.APP_ROOT_PATH = path.join(__dirname, '..');

let mainWindow: BrowserWindow | null = null;

async function startApp() {
  const PORT = await getAvailablePort();
  process.env.PORT = PORT.toString();

  // Start the Express server
  await import('../server');

  function createWindow() {
    // Instead of rendering the UI, just render a tiny control window
    mainWindow = new BrowserWindow({
      width: 400,
      height: 200,
      title: 'MyTV Server',
      webPreferences: {
        nodeIntegration: true,
      },
      resizable: false,
      autoHideMenuBar: true,
    });

    // We can just load a very simple data URI that says "Server started"
    const html = `
      <html style="background: #09090b; color: #fafafa; font-family: system-ui, sans-serif; display: flex; align-items: center; justify-content: center; text-align: center; height: 100vh; overflow: hidden; margin: 0;">
        <div>
          <h2 style="margin-bottom: 8px;">MyTV Server is Running</h2>
          <p style="margin-top: 0; margin-bottom: 24px; color: #a1a1aa;">Listening on port ${PORT}</p>
          <a href="http://localhost:${PORT}" target="_blank" style="display: inline-block; background: #fafafa; color: #09090b; text-decoration: none; padding: 8px 16px; border-radius: 6px; font-weight: 500; font-size: 14px; cursor: pointer;">Open Default Browser</a>
          <p style="color: #52525b; font-size: 12px; margin-top: 24px;">This window must remain open to run the server.<br>Access the app from any browser on your network.</p>
        </div>
      </html>
    `;
    
    mainWindow.loadURL(`data:text/html;charset=utf-8,${encodeURIComponent(html)}`);

    mainWindow.webContents.setWindowOpenHandler(({ url }) => {
      shell.openExternal(url);
      return { action: 'deny' };
    });

    // We also open the local browser just for convenience
    shell.openExternal(`http://localhost:${PORT}`);

    mainWindow.on('closed', () => {
      mainWindow = null;
    });
  }

  await app.whenReady();
  createWindow();

  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) {
      createWindow();
    }
  });
}

startApp();

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') {
    app.quit();
  }
});
