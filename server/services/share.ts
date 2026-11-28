/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Encrypted share-bundle envelope used by `/api/share/bundle` and
// `/api/share/import`.
//
// Wire format (the JSON payload that goes into the ASCII-armored
// `-----BEGIN MYTV BUNDLE-----` envelope):
//
//   {
//     type: 'mytv-recommendations-file',
//     v: 1,
//     senderId: <profile id of the sender>,
//     senderName: <display name>,
//     iv:   <base64 of 12-byte random IV>,
//     data: <base64 of AES-256-GCM ciphertext>,
//     tag:  <base64 of GCM auth tag>
//   }
//
// The encryption key is `sha256(sharedSecret)`. Both sides must
// have the same secret out of band — the receiver tries all known
// candidate secrets until one decrypts cleanly. AES-GCM's auth
// tag means a wrong key fails reliably (vs. silently producing
// garbage), so the trial loop is safe.
//
// Note: `senderId` and `senderName` are *plaintext* in the
// envelope so the receiver can look up the corresponding contact
// without having to decrypt first. The actual show data is
// inside the encrypted blob.

import crypto from "crypto";
import type { MediaType } from "../../src/lib/titleIdentity";

export interface ShareBundleData {
  senderName: string;
  shows: Array<{
    title: string;
    service?: string | null;
    // TV when left out, as in a code from before movies.
    mediaType?: MediaType;
    tmdbId?: number | null;
    posterUrl?: string | null;
  }>;
  timestamp: number;
}

export interface ShareEnvelope {
  type: "mytv-recommendations-file";
  v: 1;
  senderId: string;
  senderName: string;
  iv: string;
  data: string;
  tag: string;
}

const BEGIN_MARKER = "-----BEGIN MYTV BUNDLE-----";
const END_MARKER = "-----END MYTV BUNDLE-----";

// Match the BEGIN/END markers tolerantly — different OSes and
// keyboards substitute em-dashes / en-dashes for the literal `-`
// when the payload is copied through chat apps.
const ENVELOPE_RE =
  /[-—–]{5}BEGIN MYTV BUNDLE[-—–]{5}\s*([A-Za-z0-9+/=\s]+?)\s*[-—–]{5}END MYTV BUNDLE[-—–]{5}/;

export function encryptBundle(
  bundle: ShareBundleData,
  sharedSecret: string,
  senderId: string,
): string {
  const bundleStr = JSON.stringify(bundle);
  const key = crypto.createHash("sha256").update(sharedSecret).digest();
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv("aes-256-gcm", key, iv);

  let encrypted = cipher.update(bundleStr, "utf8", "base64");
  encrypted += cipher.final("base64");
  const authTag = cipher.getAuthTag().toString("base64");

  const envelope: ShareEnvelope = {
    type: "mytv-recommendations-file",
    v: 1,
    senderId,
    senderName: bundle.senderName,
    iv: iv.toString("base64"),
    data: encrypted,
    tag: authTag,
  };

  // ASCII-armor for easy copy-paste through any text channel.
  const base64 = Buffer.from(JSON.stringify(envelope)).toString("base64");
  return `${BEGIN_MARKER}\n${base64}\n${END_MARKER}`;
}

// Pulls the JSON envelope out of either an ASCII-armored payload
// (the BEGIN/END markers) or a raw object (already parsed). Throws
// or returns null on malformed input.
export function parseEnvelope(payload: string | object): ShareEnvelope | null {
  let candidate: any;
  if (typeof payload === "object" && payload !== null) {
    candidate = payload;
  } else if (typeof payload === "string") {
    const match = payload.match(ENVELOPE_RE);
    if (!match) return null;
    const base64 = match[1].replace(/\s+/g, "");
    try {
      candidate = JSON.parse(Buffer.from(base64, "base64").toString("utf-8"));
    } catch {
      return null;
    }
  } else {
    return null;
  }

  if (
    candidate.v !== 1 ||
    !candidate.senderId ||
    !candidate.iv ||
    !candidate.data ||
    !candidate.tag
  ) {
    return null;
  }
  return candidate as ShareEnvelope;
}

// Try a list of candidate secrets and return the first one that
// decrypts cleanly. AES-GCM's auth tag rejects wrong keys, so the
// iteration is safe (no silent corruption). Returns null if none
// of the candidates work.
export function decryptBundle(
  envelope: ShareEnvelope,
  candidateSecrets: Iterable<string>,
): { bundle: ShareBundleData } | { error: string } {
  let lastErr: any = null;
  for (const secret of candidateSecrets) {
    try {
      const key = crypto.createHash("sha256").update(secret).digest();
      const decipher = crypto.createDecipheriv(
        "aes-256-gcm",
        key,
        Buffer.from(envelope.iv, "base64"),
      );
      decipher.setAuthTag(Buffer.from(envelope.tag, "base64"));
      let decrypted = decipher.update(envelope.data, "base64", "utf8");
      decrypted += decipher.final("utf8");
      return { bundle: JSON.parse(decrypted) as ShareBundleData };
    } catch (err) {
      lastErr = err;
    }
  }
  return { error: lastErr?.message || "unknown" };
}
