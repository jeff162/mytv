import tailwindcss from "@tailwindcss/vite";
import react from "@vitejs/plugin-react";
import path from "path";
import { fileURLToPath } from "url";
import { defineConfig, loadEnv } from "vite";
import { VitePWA } from "vite-plugin-pwa";
import electron from "vite-plugin-electron/simple";
import { createRequire } from "module";
import { describeBuild } from "./scripts/build-stamp.js";

const require = createRequire(import.meta.url);
const pkg = require("./package.json");

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, ".", "");
  const mdns = env.MDNS_NAME;
  const hosts = ["mytv.local", "localhost"];
  if (mdns) {
    hosts.push(`${mdns}.local`);
  }
  return {
    plugins: [
      react(),
      tailwindcss(),
      electron({
        main: {
          entry: "electron/main.ts",
          vite: {
            build: {
              rolldownOptions: {
                // Externalize all dependencies so native modules like better-sqlite3 work
                // We exclude 'electron' because it is handled by the plugin,
                // but keep better-sqlite3 external to avoid bundling issues.
                external: [
                  "vite",
                  "rollup",
                  "fsevents",
                  ...Object.keys(pkg.dependencies || {}).filter((dep) => dep !== "electron"),
                ],
              },
            },
          },
        },
      }),
      VitePWA({
        strategies: "injectManifest",
        srcDir: "src",
        filename: "sw.ts",
        registerType: "autoUpdate",
        manifestFilename: "manifest.json",
        devOptions: {
          enabled: false,
          type: "module",
        },
        manifest: false,
      }),
    ],
    define: {
      "process.env.GEMINI_API_KEY": JSON.stringify(env.GEMINI_API_KEY),
      // Single source of truth for version + repo URL. Surfaced in
      // the About pill in Settings; type declarations live in
      // src/vite-env.d.ts.
      __APP_VERSION__: JSON.stringify(pkg.version),
      __APP_REPO_URL__: JSON.stringify(pkg.homepage || ""),
      // Read once when Vite starts, so `npm run dev` shows the commit it was started on.
      __APP_BUILD__: JSON.stringify(describeBuild()),
    },
    resolve: {
      alias: {
        "@": path.resolve(__dirname, "."),
      },
    },
    build: {
      rolldownOptions: {
        output: {
          codeSplitting: {
            groups: [
              {
                name: "react-vendor",
                test: /[\\/]node_modules[\\/](react|react-dom|scheduler)[\\/]/,
              },
              { name: "lucide", test: /[\\/]node_modules[\\/]lucide-react[\\/]/ },
              {
                name: "motion",
                test: /[\\/]node_modules[\\/](motion|motion-dom|motion-utils|framer-motion)[\\/]/,
              },
            ],
          },
        },
      },
    },
    server: {
      host: true,
      hmr: process.env.DISABLE_HMR !== "true",
      allowedHosts: hosts,
    },
  };
});
