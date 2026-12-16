import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

import { flutterMetadataFiles } from "../../scripts/generate-flutter-metadata.js";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");

test("the Flutter app's generated metadata matches package.json and LICENSE", () => {
  for (const { file, contents } of flutterMetadataFiles()) {
    assert.equal(
      fs.readFileSync(path.join(repoRoot, file), "utf8"),
      contents,
      `${file} is out of date: run npm run gen:flutter-metadata`,
    );
  }
});
