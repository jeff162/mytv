/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Chat apps often turn the markers' dashes into em or en dashes, so accept
// any of the three.
const BEGIN_MARKER = /[-—–]{5}BEGIN MYTV BUNDLE[-—–]{5}/;
const END_MARKER = /[-—–]{5}END MYTV BUNDLE[-—–]{5}/;
const BASE64 = /^[A-Za-z0-9+/=]*$/;

/**
 * The armored block in pasted text: the base64 between the first BEGIN
 * marker and the first END marker after it, without the line breaks and
 * spaces chat apps add. `damaged` when something other than base64 is
 * between them, and null when there is no block.
 *
 * The markers are found first and the payload checked after, rather than
 * with one pattern for the whole block, because such a pattern backtracks:
 * with no END marker, its time grows with the square of a run of spaces, so
 * one pasted message froze the server or the app. Each step here reads the
 * text once. The server reads codes with this too (server/services/share.ts);
 * Flutter's `_armoredPayload` in share_bundle.dart follows it.
 */
export function findArmoredBlock(text: string): { base64: string } | "damaged" | null {
  const begin = BEGIN_MARKER.exec(text);
  if (!begin) return null;
  const start = begin.index + begin[0].length;
  const end = END_MARKER.exec(text.slice(start));
  if (!end) return null;
  const payload = text.slice(start, start + end.index).replace(/\s+/g, "");
  return BASE64.test(payload) ? { base64: payload } : "damaged";
}

export const parseImportBundle = (text: string) => {
  try {
    const block = findArmoredBlock(text);
    if (block === "damaged") return null;
    let parsed: any;
    if (block) {
      parsed = JSON.parse(decodeURIComponent(escape(atob(block.base64))));
    } else {
      parsed = JSON.parse(text);
    }

    return parsed;
  } catch (e) {
    return null;
  }
};

/**
 * The counts in an import preview, as phrases ("2 new", "1 sent before",
 * "1 duplicate"), leaving out the empty ones. Re-sent shows are imported
 * again; duplicates are skipped.
 */
export const importPreviewParts = (preview: {
  newCount?: number;
  receivedBeforeCount?: number;
  duplicateCount?: number;
}): string[] => {
  const parts: string[] = [];
  if ((preview.newCount ?? 0) > 0) parts.push(`${preview.newCount} new`);
  if ((preview.receivedBeforeCount ?? 0) > 0)
    parts.push(`${preview.receivedBeforeCount} sent before`);
  if ((preview.duplicateCount ?? 0) > 0) parts.push(`${preview.duplicateCount} duplicate`);
  return parts;
};

/** Joins phrases as "a", "a and b", or "a, b and c". */
export const joinPhrases = (parts: string[]): string =>
  parts.length <= 1
    ? (parts[0] ?? "")
    : `${parts.slice(0, -1).join(", ")} and ${parts[parts.length - 1]}`;
