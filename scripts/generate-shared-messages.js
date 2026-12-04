/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `npm run gen:shared-messages`: writes shared/messages.json, the messages the
// server, the web app and Flutter must word the same, as Dart for Flutter,
// which can't read a file outside its package. The server and web import
// the JSON itself (src/lib/sharedMessages.ts). The Dart file is committed,
// like app_metadata.dart, and clients/flutter/test/shared_messages_test.dart
// fails when it no longer matches the JSON.

import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";

const messages = JSON.parse(readFileSync("shared/messages.json", "utf8"));
const out = "clients/flutter/lib/src/generated/shared_messages.dart";

// A JSON string is a valid Dart string once `$` can't start interpolation.
const dartString = (value) => JSON.stringify(value).replaceAll("$", "\\$");
const placeholders = (text) => [...text.matchAll(/\{(\w+)\}/g)].map((match) => match[1]);

const members = [];
const templates = [];
for (const [key, text] of Object.entries(messages)) {
  const names = placeholders(text);
  if (names.length === 0) {
    members.push(`  static const ${key} = ${dartString(text)};`);
    templates.push(`    '${key}': ${key},`);
    continue;
  }
  const params = names.map((name) => `Object ${name}`).join(", ");
  const fill = names.map((name) => `.replaceAll('{${name}}', '\$${name}')`).join("");
  members.push(
    `  static const ${key}Template = ${dartString(text)};`,
    `  static String ${key}(${params}) => ${key}Template${fill};`,
  );
  templates.push(`    '${key}': ${key}Template,`);
}

writeFileSync(
  out,
  `// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin
// Generated from shared/messages.json by \`npm run gen:shared-messages\`.
// Do not edit by hand.

/// Messages worded the same by the server, the web app and Flutter.
abstract final class SharedMessages {
${members.join("\n")}

  /// Every message as written in shared/messages.json, for the test that
  /// checks this file against it.
  static const templates = <String, String>{
${templates.join("\n")}
  };
}
`,
);

try {
  execFileSync("dart", ["format", out], { stdio: "inherit" });
} catch {
  console.warn(`dart format failed; run it on ${out} before committing.`);
}
