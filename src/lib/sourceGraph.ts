/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import type { MediaType } from "./titleIdentity";
import type { Source, TmdbShowData, TmdbWatchProvider } from "./types";

// How a profile's source links (aliasForSourceId, providedBySourceId) decide
// what a source and a show's service look like. Mirrored by `SourceHelper`
// in the Flutter client and held to the same results by
// test/fixtures/source-rules.json.

interface ServiceLike {
  service: string | null;
}

function sourceMapFor(sources: Source[]) {
  return new Map(sources.map((source) => [source.id, source]));
}

export function getSourceByServiceName(
  sources: Source[],
  serviceName: string | null | undefined,
): Source | null {
  // Trimmed, as Flutter's `SourceHelper` reads a service, so a stray
  // space from a backup or another device still finds its source.
  const name = serviceName?.trim().toLowerCase();
  if (!name) return null;
  return sources.find((source) => source.name.toLowerCase() === name) ?? null;
}

export function getAliasRootSource(
  source: Source,
  sources: Source[],
  visited = new Set<string>(),
): Source {
  if (visited.has(source.id)) return source;
  visited.add(source.id);
  if (!source.aliasForSourceId) return source;
  const target = sourceMapFor(sources).get(source.aliasForSourceId);
  return target ? getAliasRootSource(target, sources, visited) : source;
}

export function getEffectiveSource(source: Source, sources: Source[]): Source {
  return getAliasRootSource(source, sources);
}

export function getEffectiveActive(
  source: Source,
  sources: Source[],
  visited = new Set<string>(),
): boolean {
  if (visited.has(source.id)) return source.isActive === 1;
  visited.add(source.id);

  if (source.aliasForSourceId) {
    const target = sourceMapFor(sources).get(source.aliasForSourceId);
    return target ? getEffectiveActive(target, sources, visited) : source.isActive === 1;
  }

  if (source.isActive !== 1) return false;

  if (source.providedBySourceId) {
    const provider = sourceMapFor(sources).get(source.providedBySourceId);
    return provider ? getEffectiveActive(provider, sources, visited) : true;
  }

  return true;
}

export function getSourceLineage(
  source: Source,
  sources: Source[],
  visited = new Set<string>(),
): Source[] {
  if (visited.has(source.id)) return [];
  visited.add(source.id);

  const lineage = [source];
  const sourceMap = sourceMapFor(sources);

  if (source.aliasForSourceId) {
    const target = sourceMap.get(source.aliasForSourceId);
    return target ? lineage.concat(getSourceLineage(target, sources, visited)) : lineage;
  }

  if (source.providedBySourceId) {
    const provider = sourceMap.get(source.providedBySourceId);
    return provider ? lineage.concat(getSourceLineage(provider, sources, visited)) : lineage;
  }

  return lineage;
}

export function doesSourceDependOnSource(
  source: Source,
  targetSourceId: string,
  sources: Source[],
): boolean {
  return getSourceLineage(source, sources).some((item) => item.id === targetSourceId);
}

export function getEffectiveSourceForShow(show: ServiceLike, sources: Source[]): Source | null {
  const direct = getSourceByServiceName(sources, show.service);
  return direct ? getEffectiveSource(direct, sources) : null;
}

// The "watch on X" name to put on a show tile.
//
// The stored `show.service` is the underlying network — kept verbatim
// in the DB so it survives carrier changes (a show on Bravo stays a
// show on Bravo even if the user switches Fubo → YouTube TV). The
// display name is the resolved version: walk aliases to their root,
// then if that root is provided by another source, surface the
// carrier's alias-rooted name. If the stored service name doesn't
// match any source the user has configured, return it unchanged.
export function getDisplaySourceName(
  serviceName: string | null | undefined,
  sources: Source[],
): string {
  const name = serviceName?.trim();
  if (!name) return "";
  const direct = getSourceByServiceName(sources, name);
  if (!direct) return name;

  const aliasRoot = getAliasRootSource(direct, sources);
  if (aliasRoot.providedBySourceId) {
    const carrier = sources.find((s) => s.id === aliasRoot.providedBySourceId);
    if (carrier) return getAliasRootSource(carrier, sources).name;
  }
  return aliasRoot.name;
}

export function getBlockingSource(
  source: Source,
  sources: Source[],
  visited = new Set<string>(),
): Source | null {
  if (visited.has(source.id)) return null;
  visited.add(source.id);

  if (source.aliasForSourceId) {
    const target = sourceMapFor(sources).get(source.aliasForSourceId);
    return target ? getBlockingSource(target, sources, visited) : null;
  }

  if (source.isActive !== 1) return source;

  if (source.providedBySourceId) {
    const provider = sourceMapFor(sources).get(source.providedBySourceId);
    return provider ? getBlockingSource(provider, sources, visited) : null;
  }

  return null;
}

export function getRelationshipLabel(source: Source, sources: Source[]): string | null {
  const sourceMap = sourceMapFor(sources);
  if (source.aliasForSourceId) {
    const target = sourceMap.get(source.aliasForSourceId);
    return target ? `Same as ${target.name}` : "Same as another source";
  }
  if (source.providedBySourceId) {
    const provider = sourceMap.get(source.providedBySourceId);
    return provider ? `Via ${provider.name}` : "Provided by another source";
  }
  return source.networkName ?? null;
}

export interface ServiceSuggestions {
  // The profile's sources the show can be watched on, best first, each
  // named by its alias root so two names for one service count once.
  matches: string[];
  // TMDB's own top pick, offered only when none of the profile's sources
  // match. It is a hint: nothing picks it without the user.
  hint: string | null;
}

// Provider names in TMDB's display priority; Array.sort is stable, so ties
// keep TMDB's order.
export function byDisplayPriority(providers: TmdbWatchProvider[] | undefined): string[] {
  if (!Array.isArray(providers)) return [];
  return [...providers]
    .sort(
      (a, b) =>
        (a.display_priority ?? Number.MAX_SAFE_INTEGER) -
        (b.display_priority ?? Number.MAX_SAFE_INTEGER),
    )
    .map((provider) => provider.provider_name);
}

// Which of the profile's sources a show is on, from the TMDB data stored
// with it. Candidates are TMDB's current providers for the watch region
// (subscription, then ad-supported, then free, each in TMDB's order), then
// the show's original networks. A candidate matches a source by name, or
// an OTA source by its network name. Aliases and carried channels need no
// graph walk to match, because each is a source with its own name; aliases
// are walked only to merge matches that are one service. A carried channel
// stays itself (Bravo, not the carrier), as a show's stored service does.
// Mirrored by `SourceHelper.suggestServices` in the Flutter client and held
// to the same results by test/fixtures/service-suggestions.json.
export function suggestServices(
  tmdbData: TmdbShowData | null | undefined,
  sources: Source[],
): ServiceSuggestions {
  const providers = tmdbData?.watch_providers;
  const candidates = [
    ...byDisplayPriority(providers?.flatrate),
    ...byDisplayPriority(providers?.ads),
    ...byDisplayPriority(providers?.free),
    ...(tmdbData?.networks ?? []).map((network) => network.name),
  ]
    .map((name) => (typeof name === "string" ? name.trim() : ""))
    .filter((name) => name.length > 0);

  const sortedSources = [...sources].sort((a, b) =>
    a.name.toLowerCase().localeCompare(b.name.toLowerCase()),
  );
  const matches: string[] = [];
  const seenRoots = new Set<string>();
  for (const candidate of candidates) {
    const key = candidate.toLowerCase();
    for (const source of sortedSources) {
      const matchesName = source.name.trim().toLowerCase() === key;
      const matchesNetwork =
        source.type === "ota" && (source.networkName ?? "").trim().toLowerCase() === key;
      if (!matchesName && !matchesNetwork) continue;
      const root = getAliasRootSource(source, sources);
      if (seenRoots.has(root.id)) continue;
      seenRoots.add(root.id);
      matches.push(root.name);
    }
  }

  return { matches, hint: matches.length === 0 ? (candidates[0] ?? null) : null };
}

// Which of the profile's sources a recommendation can be watched on, for
// its card and for the service Accept gives the show. TMDB's providers
// decide, as Add Show's suggestions do. The recommendation's own service
// is where the recommender watches it, which says nothing about this
// profile, so it counts only when TMDB matched none of the sources (a
// title typed in by hand has no TMDB data) and it is one of them. A movie
// has none, because its availability is worked out from all its
// providers (movieAvailability.ts). Mirrored by
// `SourceHelper.recommendationServices` in the Flutter client and held to
// the same results by test/fixtures/recommendation-services.json.
export function recommendationServices(
  rec: { mediaType: MediaType; service?: string | null },
  tmdbData: TmdbShowData | null | undefined,
  sources: Source[],
): string[] {
  if (rec.mediaType === "movie") return [];
  const { matches } = suggestServices(tmdbData, sources);
  if (matches.length > 0) return matches;
  const own = getSourceByServiceName(sources, rec.service);
  return own ? [getAliasRootSource(own, sources).name] : [];
}

// Where a show is available when it is on none of the profile's sources,
// so its recommendation card says so instead of leaving the line blank:
// the services streaming it (subscription, then ad-supported, then free,
// each in TMDB's order, a name once), else whether it can only be rented or
// bought, else not streaming. Null without TMDB data, when nothing is
// known. Mirrored by `SourceHelper.elsewhereAvailability` in the Flutter
// client and held to the same results by the `elsewhere` cases in
// test/fixtures/recommendation-services.json.
export type ElsewhereAvailability =
  { kind: "streaming"; names: string[] } | { kind: "rentOrBuy" } | { kind: "notStreaming" };

export function elsewhereAvailability(
  tmdbData: TmdbShowData | null | undefined,
): ElsewhereAvailability | null {
  if (!tmdbData) return null;
  const providers = tmdbData.watch_providers;
  const clean = (names: string[]) =>
    names.map((name) => (typeof name === "string" ? name.trim() : "")).filter(Boolean);
  const streaming = [
    ...new Set(
      clean([
        ...byDisplayPriority(providers?.flatrate),
        ...byDisplayPriority(providers?.ads),
        ...byDisplayPriority(providers?.free),
      ]),
    ),
  ];
  if (streaming.length > 0) return { kind: "streaming", names: streaming };
  const stores = clean([
    ...byDisplayPriority(providers?.rent),
    ...byDisplayPriority(providers?.buy),
  ]);
  return stores.length > 0 ? { kind: "rentOrBuy" } : { kind: "notStreaming" };
}
