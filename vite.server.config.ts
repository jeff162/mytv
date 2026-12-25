/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The server as one file that runs on plain Node (`npm run build:server`), for the headless Linux
// packages (docs/hosting.md → "Headless Linux server packages"). A checkout runs server.ts
// through tsx, which is a dev dependency and so not in a package.
//
// A config of its own rather than an option on vite.config.ts, whose Electron plugin rewrites
// dist-electron/ on every build.
//
// The packages in `dependencies` stay outside the bundle, as in the Electron main process build,
// and the package copies them as node_modules. Everything else the server imports is bundled: its
// own code, the parts of src/lib it shares with the web app, and any dev dependency those reach,
// which a package's node_modules would not have.

import { createRequire } from "module";
import { defineConfig } from "vite";
import { describeBuild } from "./scripts/build-stamp.js";
import { createNotices } from "./scripts/thirdPartyNotices.js";

const require = createRequire(import.meta.url);
const pkg = require("./package.json");

export default defineConfig({
  plugins: [createNotices({ title: "Third-party software bundled into the MyTV server." })()],
  ssr: { noExternal: true },
  // Which build this is, for the server's first log line, and the repository it looks for new
  // releases in (server/buildInfo.ts).
  define: {
    __APP_VERSION__: JSON.stringify(pkg.version),
    __APP_BUILD__: JSON.stringify(describeBuild()),
    __APP_REPO_URL__: JSON.stringify(pkg.homepage || ""),
  },
  // public/ holds the web app's icons and manifest, which the web build copies into dist/.
  publicDir: false,
  build: {
    ssr: "server.ts",
    outDir: "dist-server",
    emptyOutDir: true,
    target: "node24",
    rolldownOptions: {
      // vite is loaded only by the dev server, which a bundle never starts (server.ts).
      external: ["vite", ...Object.keys(pkg.dependencies || {})],
      output: { entryFileNames: "server.js" },
    },
  },
});
