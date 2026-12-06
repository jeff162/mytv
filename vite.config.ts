import tailwindcss from "@tailwindcss/vite";
import react from "@vitejs/plugin-react";
import path from "path";
import { fileURLToPath } from "url";
import { defineConfig, loadEnv } from "vite";
import { VitePWA } from "vite-plugin-pwa";
import electron from "vite-plugin-electron/simple";
import { createRequire } from "module";
import { describeBuild } from "./scripts/build-stamp.js";
import { NOTICES_FILE, createNotices } from "./scripts/thirdPartyNotices.js";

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
  // The licenses of the packages each bundle carries, which minification would otherwise strip.
  // The app and its service worker are separate builds into the same folder, so they share one
  // file; scripts/packageNotices.js folds both files into the Electron package's notices.
  const webNotices = createNotices({ title: "Third-party software in the MyTV web app." });
  // The version and build stamp, for the web app's About and for the server bundled into the main
  // process, which logs which build it is (server/buildInfo.ts). The stamp is read once when Vite
  // starts, so `npm run dev` shows the commit it was started on.
  const buildDefines = {
    __APP_VERSION__: JSON.stringify(pkg.version),
    __APP_BUILD__: JSON.stringify(describeBuild()),
  };
  const mainNotices = createNotices({
    title: "Third-party software in the MyTV desktop app's main process.",
  });
  return {
    plugins: [
      react(),
      tailwindcss(),
      webNotices(),
      electron({
        main: {
          entry: "electron/main.ts",
          vite: {
            plugins: [mainNotices()],
            define: buildDefines,
            build: {
              // vite-plugin-electron leaves the folder in place so a preload build can share it.
              // There is no preload build, and without this every build's hashed chunks pile up
              // and are all packed, since package.json packs dist-electron/**/*.
              emptyOutDir: true,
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
        injectManifest: {
          plugins: [webNotices()],
        },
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
      ...buildDefines,
      __APP_REPO_URL__: JSON.stringify(pkg.homepage || ""),
      __APP_NOTICES_URL__: JSON.stringify(`/${NOTICES_FILE}`),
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
