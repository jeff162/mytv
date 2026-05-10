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
        NODE_ENV: 'production',
        PORT: 3000,
        AUTHORIZATION_REQUIRED: 'false'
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
