/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import type { Source } from './types';

interface ServiceLike {
  service: string | null;
}

function sourceMapFor(sources: Source[]) {
  return new Map(sources.map((source) => [source.id, source]));
}

export function getSourceByServiceName(sources: Source[], serviceName: string | null | undefined): Source | null {
  if (!serviceName) return null;
  return sources.find((source) => source.name.toLowerCase() === serviceName.toLowerCase()) ?? null;
}

export function getAliasRootSource(source: Source, sources: Source[], visited = new Set<string>()): Source {
  if (visited.has(source.id)) return source;
  visited.add(source.id);
  if (!source.aliasForSourceId) return source;
  const target = sourceMapFor(sources).get(source.aliasForSourceId);
  return target ? getAliasRootSource(target, sources, visited) : source;
}

export function getEffectiveSource(source: Source, sources: Source[]): Source {
  return getAliasRootSource(source, sources);
}

export function getEffectiveActive(source: Source, sources: Source[], visited = new Set<string>()): boolean {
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

export function getSourceLineage(source: Source, sources: Source[], visited = new Set<string>()): Source[] {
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

export function doesSourceDependOnSource(source: Source, targetSourceId: string, sources: Source[]): boolean {
  return getSourceLineage(source, sources).some((item) => item.id === targetSourceId);
}

export function getEffectiveSourceForShow(show: ServiceLike, sources: Source[]): Source | null {
  const direct = getSourceByServiceName(sources, show.service);
  return direct ? getEffectiveSource(direct, sources) : null;
}

export function getBlockingSource(source: Source, sources: Source[], visited = new Set<string>()): Source | null {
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
    return target ? `Same as ${target.name}` : 'Same as another source';
  }
  if (source.providedBySourceId) {
    const provider = sourceMap.get(source.providedBySourceId);
    return provider ? `Via ${provider.name}` : 'Provided by another source';
  }
  return source.networkName ?? null;
}
