/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import crypto from "crypto";

// SHA-256 of a document's canonical JSON, which backups and share codes
// carry to show they arrived intact: object keys sorted at every level,
// array order kept, and a JSON round trip first so the producer's
// in-memory values (undefined fields, Dates) hash the same as the parsed
// file. Canonical form means any reader that parses and re-serializes the
// document, in any language, computes the same hash; nothing depends on key
// order surviving. Flutter's `canonicalJson` (backup_export.dart) writes the
// same text. Nothing is signed or encrypted, so this detects corruption, not
// tampering.
function canonicalJson(value: unknown): string {
  const sortKeys = (v: unknown): unknown => {
    if (Array.isArray(v)) return v.map(sortKeys);
    if (v && typeof v === "object") {
      const out: Record<string, unknown> = {};
      for (const key of Object.keys(v as Record<string, unknown>).sort()) {
        out[key] = sortKeys((v as Record<string, unknown>)[key]);
      }
      return out;
    }
    return v;
  };
  return JSON.stringify(sortKeys(JSON.parse(JSON.stringify(value))));
}

export function computeIntegrityHash(payloadWithoutHash: object): string {
  return crypto.createHash("sha256").update(canonicalJson(payloadWithoutHash)).digest("hex");
}
