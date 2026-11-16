import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const mainPath = path.join(path.dirname(fileURLToPath(import.meta.url)), "../../electron/main.ts");

// Server modules open the database as they load, so the Electron main process must load them only
// after it has pointed DB_NAME at the data folder (see `startApp`). A static import runs first and
// opens `mytv.db` in the folder the app was started from.
test("the Electron main process loads server modules only after startup sets DB_NAME", () => {
  const source = fs.readFileSync(mainPath, "utf8");
  const staticServerImports = source
    .split("\n")
    .filter((line) =>
      /^\s*import\s[^(]*from\s+["']\.\.\/(server|server\.ts|database-migrations)/.test(line),
    );
  assert.deepEqual(staticServerImports, []);
  assert.match(source, /await import\("\.\.\/server"\)/);
});
