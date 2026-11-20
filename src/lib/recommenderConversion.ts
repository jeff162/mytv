/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The one-time conversion of recommenders kept as text into recommender
// rows (src/lib/recommenders.ts): a recommendation's free-text recommender
// and the "Recommended by" line Accept used to write into a show's notes.
// Used by migration 34 and backup format 6, and mirrored by Flutter's
// `recommender_conversion.dart` (local database version 11 and restoring
// an older backup), held to the same results by
// test/fixtures/recommender-conversion.json. Nothing writes the old text
// any more, so these rules describe data already stored and must not
// change.

/**
 * The names in a free-text recommender. Imports joined several with ", ",
 * so the text is split on commas; a name repeated, ignoring case, counts
 * once.
 */
export function splitRecommenderNames(text: string | null | undefined): string[] {
  const names: string[] = [];
  for (const part of (text ?? "").split(",")) {
    const name = part.trim();
    if (name && !names.some((n) => n.toLowerCase() === name.toLowerCase())) names.push(name);
  }
  return names;
}

const ACCEPT_PREFIX = "Recommended by ";

/**
 * A show's notes as Accept wrote them, `Recommended by NAME`, then the
 * recommendation's notes in quotes after a blank line when it had some,
 * then a newline, and then whatever the user typed after. Returns the
 * names and the notes without the line and with the quotes taken off;
 * notes that do not start that way are returned unchanged with no names.
 * The quoted part ends at the first quote that ends a line, or at a quote
 * that ends the notes.
 */
export function convertAcceptNotes(comments: string | null | undefined): {
  names: string[];
  comments: string | null;
} {
  const text = comments ?? null;
  if (text === null || !text.startsWith(ACCEPT_PREFIX)) return { names: [], comments: text };
  const lineEnd = text.indexOf("\n");
  const names = splitRecommenderNames(
    text.slice(ACCEPT_PREFIX.length, lineEnd < 0 ? undefined : lineEnd),
  );
  if (names.length === 0) return { names: [], comments: text };

  let rest = lineEnd < 0 ? "" : text.slice(lineEnd + 1);
  if (rest.startsWith('\n"')) {
    const quoted = rest.slice(2);
    const close = quoted.indexOf('"\n');
    if (close >= 0) {
      rest = quoted.slice(0, close) + "\n" + quoted.slice(close + 2);
    } else if (quoted.endsWith('"')) {
      rest = quoted.slice(0, -1);
    }
  }
  const kept = rest.replace(/^\n+/, "").replace(/\s+$/, "");
  return { names, comments: kept === "" ? null : kept };
}
