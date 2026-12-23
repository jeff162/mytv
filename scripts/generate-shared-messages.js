/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `npm run gen:shared-messages`: writes the text both clients must word the
// same as Dart for Flutter, which can't read a file outside its package:
//
// - shared/messages.json, the messages the server, the web app and Flutter
//   give.
// - shared/certificate-panel.json, the certificate panel's text, which is
//   long and the same in both apps.
// - shared/protocol.json, the API protocol version every request carries
//   (src/lib/protocol.ts).
//
// The server and web import the JSON itself (src/lib/sharedMessages.ts). The
// Dart files are committed, like app_metadata.dart, and
// clients/flutter/test/shared_messages_test.dart fails when one no longer
// matches its JSON.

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

const panel = JSON.parse(readFileSync("shared/certificate-panel.json", "utf8"));
const panelOut = "clients/flutter/lib/src/generated/certificate_panel_text.dart";
const { devices, ...texts } = panel;
const stringList = (values) => `[${values.map(dartString).join(", ")}]`;

writeFileSync(
  panelOut,
  `// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin
// Generated from shared/certificate-panel.json by \`npm run gen:shared-messages\`.
// Do not edit by hand.

/// The certificate panel's text, the same in the web app and Flutter.
abstract final class CertificatePanelText {
${Object.entries(texts)
  .map(([key, text]) => `  static const ${key} = ${dartString(text)};`)
  .join("\n")}

  static const devices = <CertificateDeviceText>[
${devices
  .map(
    (device) => `    CertificateDeviceText(
      id: ${dartString(device.id)},
      name: ${dartString(device.name)},
      steps: ${stringList(device.steps)},
      lastStepStandsOut: ${device.lastStepStandsOut},
      firstStepCopiesAddress: ${device.firstStepCopiesAddress},
      note: ${dartString(device.note)},
      install: ${dartString(device.install)},
      removing: ${dartString(device.removing)},
    ),`,
  )
  .join("\n")}
  ];

  /// The text as shared/certificate-panel.json holds it, for the test that
  /// checks this file against it.
  static Map<String, Object> toJson() => {
${Object.keys(texts)
  .map((key) => `    '${key}': ${key},`)
  .join("\n")}
    'devices': [for (final device in devices) device.toJson()],
  };
}

/// One kind of device's steps for installing the certificate.
class CertificateDeviceText {
  const CertificateDeviceText({
    required this.id,
    required this.name,
    required this.steps,
    required this.lastStepStandsOut,
    required this.firstStepCopiesAddress,
    required this.note,
    required this.install,
    required this.removing,
  });

  final String id;
  final String name;
  final List<String> steps;

  /// The last step is easy to miss, so it is shown apart from the rest.
  final bool lastStepStandsOut;

  /// The first step has buttons that open the server's address in Safari and copy it, for an
  /// iPhone, where only Safari can install the certificate.
  final bool firstStepCopiesAddress;

  /// Shown after the steps; empty for none.
  final String note;

  /// How to install MyTV once the certificate is trusted.
  final String install;
  final String removing;

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'steps': steps,
    'lastStepStandsOut': lastStepStandsOut,
    'firstStepCopiesAddress': firstStepCopiesAddress,
    'note': note,
    'install': install,
    'removing': removing,
  };
}
`,
);

const protocol = JSON.parse(readFileSync("shared/protocol.json", "utf8"));
const protocolOut = "clients/flutter/lib/src/generated/protocol.dart";
writeFileSync(
  protocolOut,
  `// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin
// Generated from shared/protocol.json by \`npm run gen:shared-messages\`.
// Do not edit by hand.

/// The API protocol this build speaks, sent on every request
/// (src/lib/protocol.ts says when the version goes up).
abstract final class ApiProtocol {
  static const version = ${protocol.version};
  static const header = ${dartString(protocol.header)};

  /// As shared/protocol.json holds it, for the test that checks this file
  /// against it.
  static Map<String, Object> toJson() => {'version': version, 'header': header};
}
`,
);

for (const file of [out, panelOut, protocolOut]) {
  try {
    execFileSync("dart", ["format", file], { stdio: "inherit" });
  } catch {
    console.warn(`dart format failed; run it on ${file} before committing.`);
  }
}
