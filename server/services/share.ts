/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Share codes: the message a Friends share sends, built by
// `/api/share/bundle` and read by `/api/share/import`. Flutter builds and
// reads the same message (`share_bundle.dart`), and
// test/fixtures/share-bundle.json holds both to the same text, so change the
// format there first.
//
// - The message lists the shows readably, so a friend without MyTV can read
//   it, and ends in an armored block that MyTV imports. Someone sending it to
//   a friend without MyTV can drop the block.
// - The block is base64 of the code's JSON, because chat apps rewrite text
//   (quotes, dashes, line breaks) and base64 has nothing for them to rewrite.
//   The JSON carries an integrity hash so a block damaged on the way is
//   refused rather than imported wrong.
// - Nothing is signed or encrypted. Anyone who has seen a profile id can make
//   a code naming it as the sender, which allows nothing worse than unwanted
//   recommendations. A secret shared with every friend would not prevent it,
//   since any friend could forge one too (docs/architecture.md, "Importing a
//   share code").

import { computeIntegrityHash } from "../integrityHash";
import type { MediaType } from "../../src/lib/titleIdentity";

export interface ShareShow {
  title: string;
  service?: string | null;
  // TV when left out.
  mediaType?: MediaType;
  tmdbId?: number | null;
  posterUrl?: string | null;
}

// The readable contents of a code, which the web shows the sender.
export interface ShareBundleData {
  senderName: string;
  shows: ShareShow[];
  timestamp: number;
}

export const SHARE_CODE_TYPE = "mytv-recommendations-file";
export const SHARE_CODE_VERSION = 2;

export interface ShareCode {
  type: typeof SHARE_CODE_TYPE;
  v: typeof SHARE_CODE_VERSION;
  senderId: string;
  senderName: string;
  shows: ShareShow[];
  timestamp: number;
  integrityHash: string;
}

const BEGIN_MARKER = "-----BEGIN MYTV BUNDLE-----";
const END_MARKER = "-----END MYTV BUNDLE-----";

// Match the BEGIN/END markers tolerantly — different OSes and
// keyboards substitute em-dashes / en-dashes for the literal `-`
// when the payload is copied through chat apps.
const ENVELOPE_RE =
  /[-—–]{5}BEGIN MYTV BUNDLE[-—–]{5}\s*([A-Za-z0-9+/=\s]+?)\s*[-—–]{5}END MYTV BUNDLE[-—–]{5}/;

// Field order is the order both clients write, which the shared fixture's
// text depends on; the hash does not.
export function buildShareCode(senderId: string, bundle: ShareBundleData): ShareCode {
  const content = {
    type: SHARE_CODE_TYPE,
    v: SHARE_CODE_VERSION,
    senderId,
    senderName: bundle.senderName,
    shows: bundle.shows.map((show) => ({
      title: show.title,
      service: show.service ?? null,
      mediaType: show.mediaType ?? "tv",
      tmdbId: show.tmdbId ?? null,
      posterUrl: show.posterUrl ?? null,
    })),
    timestamp: bundle.timestamp,
  } as const;
  return { ...content, integrityHash: computeIntegrityHash(content) };
}

// The message to send: the shows readably, then the block MyTV imports.
export function shareMessage(code: ShareCode): string {
  const lines = code.shows.map((show) =>
    show.service ? `• ${show.title} (${show.service})` : `• ${show.title}`,
  );
  const block = Buffer.from(JSON.stringify(code)).toString("base64");
  return [
    `${code.senderName} recommends:`,
    ...lines,
    "",
    "In MyTV, copy this whole message and choose Import:",
    BEGIN_MARKER,
    block,
    END_MARKER,
  ].join("\n");
}

export type ReadShareCode =
  | { ok: true; code: ShareCode }
  // `notACode`: no share code at all.
  // `newer` / `older`: a share code of a later or earlier version than this
  // one, which updating MyTV at the receiving or sending end fixes.
  // `damaged`: a share code changed on the way, which sending it again fixes.
  | { ok: false; reason: "notACode" | "newer" | "older" | "damaged" };

// Reads a code from pasted text (the whole message, or only its block) or
// from the code's JSON already parsed, as a recommendations file is.
export function readShareCode(payload: unknown): ReadShareCode {
  let candidate: unknown = payload;
  if (typeof payload === "string") {
    const match = payload.match(ENVELOPE_RE);
    if (!match) return { ok: false, reason: "notACode" };
    try {
      const base64 = match[1].replace(/\s+/g, "");
      candidate = JSON.parse(Buffer.from(base64, "base64").toString("utf-8"));
    } catch {
      return { ok: false, reason: "damaged" };
    }
  }
  if (typeof candidate !== "object" || candidate === null || Array.isArray(candidate)) {
    return { ok: false, reason: typeof payload === "string" ? "damaged" : "notACode" };
  }
  const { integrityHash, ...content } = candidate as Record<string, unknown>;
  if (content.type !== SHARE_CODE_TYPE) return { ok: false, reason: "notACode" };
  if (content.v !== SHARE_CODE_VERSION) {
    if (typeof content.v !== "number") return { ok: false, reason: "damaged" };
    return { ok: false, reason: content.v > SHARE_CODE_VERSION ? "newer" : "older" };
  }
  if (
    typeof integrityHash !== "string" ||
    integrityHash !== computeIntegrityHash(content) ||
    typeof content.senderId !== "string" ||
    !content.senderId ||
    !Array.isArray(content.shows)
  ) {
    return { ok: false, reason: "damaged" };
  }
  return { ok: true, code: candidate as ShareCode };
}
