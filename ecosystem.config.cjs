/**
 * PM2 Ecosystem Configuration for MyTV
 * Use this to run MyTV as a background service.
 *
 * Common commands:
 *   pm2 start ecosystem.config.cjs   # first-time start
 *   pm2 stop mytv                    # halt the running process
 *   pm2 restart mytv                 # re-exec with the same captured env (code-only change)
 *   pm2 startup && pm2 save          # run on boot
 *
 * Gotcha — `pm2 stop`/`pm2 restart` do NOT re-read this file or .env.
 * PM2 captures env into its in-memory process descriptor when an app
 * is first added, and stop/restart reuse that descriptor. So if you
 * edit .env or this file and only do `pm2 stop mytv && pm2 start mytv`,
 * the new values are silently ignored. After a config change use:
 *
 *   pm2 delete mytv                  # drop the cached descriptor
 *   pm2 start ecosystem.config.cjs   # rebuild from the file
 *   pm2 save                         # persist for the next boot
 *
 * Or, more robustly, `pm2 startOrReload ecosystem.config.cjs` — it
 * re-reads the file every time and updates the descriptor in place.
 */

module.exports = {
  apps: [
    {
      name: 'mytv',
      script: 'server.ts',
      interpreter: 'node',
      // We use 'tsx' to run the TypeScript server directly if not compiled,
      // or 'node' if using the production build process.
      // Since our 'start' script in package.json uses 'node', 
      // we'll point to the same entry logic.
      args: '',
      node_args: '--import tsx', // Allows running .ts files directly with Node 20+
      env: {
        // PORT and AUTHORIZATION_REQUIRED are intentionally NOT set
        // here. dotenv.config() in server.ts reads them from .env,
        // and dotenv doesn't override existing process.env values —
        // setting them here would silently shadow .env. NODE_ENV is
        // kept because it's a PM2-specific concern (run the server
        // in production mode regardless of the dev shell).
        NODE_ENV: 'production'
      },
      // Restart on crash
      autorestart: true,
      watch: false,
      max_memory_restart: '300M',
      // Logging
      log_date_format: 'YYYY-MM-DD HH:mm:ss',
      error_file: './logs/error.log',
      out_file: './logs/out.log',
      merge_logs: true
    },
  ],
};
