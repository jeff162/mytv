/**
 * PM2 Ecosystem Configuration for MyTV
 * Use this to run MyTV as a background service.
 * 
 * To Start: pm2 start ecosystem.config.cjs
 * To stop:  pm2 stop mytv
 * To start on boot: pm2 startup && pm2 save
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
