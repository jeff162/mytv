/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Which poster addresses MyTV loads. Mirrored by `ShowPayloadHelper.readPosterUrl`
// in the Flutter client; both are held to test/fixtures/poster-addresses.json.
//
// - A poster address comes from whoever wrote the row, and share codes and household sends come
//   from another person, so an address taken as sent would have every household device fetch
//   whatever the sender chose, including addresses on the household network. Only two forms
//   are loaded: a TMDB image address, and the server's image proxy for one (`tmdbPosterProxyUrl`),
//   which is relative to the server that served the page.
// - Both forms are matched exactly, as the address is built, so nothing that parses differently
//   (a port, credentials, a query, dot segments, a different encoding) gets through.
// - Shows and recommendations imported from a share code or household send keep the address only
//   when it is one of these; both clients also check every address when rendering, which covers
//   rows written by any other path.

export const TMDB_IMAGE_BASE = "https://image.tmdb.org/t/p";

const IMAGE_PROXY_PREFIX = "/api/image-proxy?url=";

// TMDB_IMAGE_BASE, a size and a `poster_path`: `/t/p/<size>/<file>.<ext>`.
const TMDB_IMAGE_URL = new RegExp(
  `^${TMDB_IMAGE_BASE.replace(/\./g, "\\.")}/[a-z0-9_]+/[A-Za-z0-9_-]+\\.(jpe?g|png|webp|svg)$`,
);

/** The file extension of a TMDB image address, or null when `raw` is not exactly one. */
export function tmdbImageExtension(raw: string): string | null {
  return TMDB_IMAGE_URL.exec(raw)?.[1] ?? null;
}

/** `raw` when it is a poster address MyTV loads, otherwise null. */
export function readPosterUrl(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  if (!raw.startsWith(IMAGE_PROXY_PREFIX)) return tmdbImageExtension(raw) ? raw : null;
  let inner: string;
  try {
    inner = decodeURIComponent(raw.slice(IMAGE_PROXY_PREFIX.length));
  } catch {
    return null;
  }
  const exact = raw === IMAGE_PROXY_PREFIX + encodeURIComponent(inner);
  return exact && tmdbImageExtension(inner) ? raw : null;
}
