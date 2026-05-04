import tailwindcss from '@tailwindcss/vite';
import react from '@vitejs/plugin-react';
import path from 'path';
import {defineConfig, loadEnv} from 'vite';
import { VitePWA } from 'vite-plugin-pwa';
import electron from 'vite-plugin-electron/simple';

export default defineConfig(({mode}) => {
  const env = loadEnv(mode, '.', '');
  const mdns = env.MDNS_NAME;
  const hosts = ['mytv.local', 'localhost'];
  if (mdns) {
    hosts.push(`${mdns}.local`);
  }
  return {
    plugins: [
      react(), 
      tailwindcss(),
      electron({
        main: {
          entry: 'electron/main.ts',
          vite: {
            build: {
              rollupOptions: {
                external: ['vite', 'rollup', 'fsevents']
              }
            }
          }
        },
      }),
      VitePWA({
        strategies: 'injectManifest',
        srcDir: 'src',
        filename: 'sw.ts',
        registerType: 'autoUpdate',
        manifestFilename: 'manifest.json',
        devOptions: {
          enabled: false,
          type: 'module',
        },
        manifest: false
      })
    ],
    define: {
      'process.env.GEMINI_API_KEY': JSON.stringify(env.GEMINI_API_KEY),
    },
    resolve: {
      alias: {
        '@': path.resolve(__dirname, '.'),
      },
    },
    build: {
      rollupOptions: {
        output: {
          manualChunks: {
            'react-vendor': ['react', 'react-dom'],
            'lucide': ['lucide-react'],
            'motion': ['motion']
          }
        }
      }
    },
    server: {
      host: true,
      // Toggles Hot Module Replacement.
      // DISABLE_HMR is typically set by browser-based AI editors (e.g. AI Studio)
      // to prevent their preview panel from flickering or crashing while the 
      // agent performs edits. This only affects the agent's environment, not
      // any local copies. Best not to modify this.
      hmr: process.env.DISABLE_HMR !== 'true',
      allowedHosts: hosts,
    },
  };
});
