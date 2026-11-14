/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { mkdirSync, readFileSync, writeFileSync } from "node:fs";

const packageJson = JSON.parse(readFileSync("package.json", "utf8"));

const dartString = (value) => JSON.stringify(value ?? "");

const contents = `// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin
// Generated from package.json. Do not edit by hand.

const myTvProductVersion = ${dartString(packageJson.version)};
const myTvRepoUrl = ${dartString(packageJson.homepage)};
`;

writeFileSync("clients/flutter/lib/src/generated/app_metadata.dart", contents);

const licenseText = readFileSync("LICENSE", "utf8");
mkdirSync("clients/flutter/assets/legal", { recursive: true });
writeFileSync("clients/flutter/assets/legal/LICENSE", licenseText);
