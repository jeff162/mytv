/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The Flutter app's copies of the product version, repository URL and license, generated from the
// root package.json and LICENSE because Flutter cannot read them. The copies are committed, so a
// test (server/tests/flutterMetadata.test.ts) fails when they fall behind the originals, and
// `npm run release` regenerates them when it sets the version.

import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

/** Each generated file's path from the repository root, and what it should contain. */
export function flutterMetadataFiles() {
  const packageJson = JSON.parse(readFileSync(path.join(repoRoot, "package.json"), "utf8"));
  const dartString = (value) => JSON.stringify(value ?? "");
  const metadata = `// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin
// Generated from package.json. Do not edit by hand.

const myTvProductVersion = ${dartString(packageJson.version)};
const myTvRepoUrl = ${dartString(packageJson.homepage)};
`;
  return [
    { file: "clients/flutter/lib/src/generated/app_metadata.dart", contents: metadata },
    {
      file: "clients/flutter/assets/legal/LICENSE",
      contents: readFileSync(path.join(repoRoot, "LICENSE"), "utf8"),
    },
  ];
}

export function generateFlutterMetadata() {
  for (const { file, contents } of flutterMetadataFiles()) {
    const target = path.join(repoRoot, file);
    mkdirSync(path.dirname(target), { recursive: true });
    writeFileSync(target, contents);
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  generateFlutterMetadata();
}
