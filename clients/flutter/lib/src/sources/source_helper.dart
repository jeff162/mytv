// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_models.dart';

class SourceHelper {
  const SourceHelper._();

  /// The services offered as tiles before they are added, and as picker
  /// suggestions, as the web's `MAJOR_SERVICES`.
  static const majorServices = <({String name, String type})>[
    (name: 'Netflix', type: 'streaming'),
    (name: 'Disney+', type: 'streaming'),
    (name: 'Prime Video', type: 'streaming'),
    (name: 'Hulu', type: 'streaming'),
    (name: 'Apple TV+', type: 'streaming'),
    (name: 'Max', type: 'streaming'),
    (name: 'Paramount+', type: 'streaming'),
    (name: 'Peacock', type: 'streaming'),
    (name: 'YouTube TV', type: 'streaming'),
    (name: 'Over the Air', type: 'ota'),
  ];

  /// Whether the source can be watched now, as the web's
  /// `getEffectiveActive`: an alias follows the source it names, and a
  /// carried channel also needs its provider. A link to a missing source
  /// falls back to the source's own state.
  static bool effectiveActive(
    LocalSource source,
    List<LocalSource> sources, [
    Set<String>? visited,
  ]) {
    final seen = visited ?? <String>{};
    if (!seen.add(source.id)) return source.isActive;

    final aliasForSourceId = normalizeOptionalValue(source.aliasForSourceId);
    if (aliasForSourceId != null) {
      final target = sourceById(sources, aliasForSourceId);
      return target == null
          ? source.isActive
          : effectiveActive(target, sources, seen);
    }

    if (!source.isActive) return false;

    final providedBySourceId = normalizeOptionalValue(
      source.providedBySourceId,
    );
    if (providedBySourceId != null) {
      final provider = sourceById(sources, providedBySourceId);
      return provider == null || effectiveActive(provider, sources, seen);
    }

    return true;
  }

  /// Whether [source] relies on the source with [targetId]: itself, a
  /// source it is the same as, or a provider that carries it, followed
  /// down the chain, as the web's `doesSourceDependOnSource`.
  static bool dependsOnSource(
    LocalSource source,
    String targetId,
    List<LocalSource> sources,
  ) {
    final seen = <String>{};
    LocalSource? current = source;
    while (current != null && seen.add(current.id)) {
      if (current.id == targetId) return true;
      final next =
          normalizeOptionalValue(current.aliasForSourceId) ??
          normalizeOptionalValue(current.providedBySourceId);
      current = next == null ? null : sourceById(sources, next);
    }
    return false;
  }

  /// The line under a source's tile, as the web's `getRelationshipLabel`.
  static String? relationshipLabel(
    LocalSource source,
    List<LocalSource> sources,
  ) {
    final aliasForSourceId = normalizeOptionalValue(source.aliasForSourceId);
    if (aliasForSourceId != null) {
      final target = sourceById(sources, aliasForSourceId);
      return target == null
          ? 'Same as another source'
          : 'Same as ${target.name}';
    }
    final providedBySourceId = normalizeOptionalValue(
      source.providedBySourceId,
    );
    if (providedBySourceId != null) {
      final provider = sourceById(sources, providedBySourceId);
      return provider == null
          ? 'Provided by another source'
          : 'Via ${provider.name}';
    }
    return normalizeOptionalValue(source.networkName);
  }

  static String buildSubtitle(LocalSource source) {
    return [
      source.type,
      source.isActive ? 'active' : 'inactive',
      if (source.networkName != null && source.networkName!.isNotEmpty)
        source.networkName!,
      if (source.aliasForSourceId != null &&
          source.aliasForSourceId!.isNotEmpty)
        'alias:${source.aliasForSourceId!}',
      if (source.providedBySourceId != null &&
          source.providedBySourceId!.isNotEmpty)
        'provider:${source.providedBySourceId!}',
      if (source.suspendedAt case final suspendedAt?)
        'suspended:${DateTime.fromMillisecondsSinceEpoch(suspendedAt, isUtc: true).toIso8601String()}',
    ].join(' • ');
  }

  static String? normalizeOptionalValue(String? value) {
    if (value == null || value.trim().isEmpty) {
      return null;
    }
    return value.trim();
  }

  static bool isShowSuspended(LocalShow show, List<LocalSource> sources) {
    final serviceName = show.service?.trim();
    if (serviceName == null || serviceName.isEmpty) {
      return false;
    }

    final matchingSource = sourceByServiceName(sources, serviceName);
    return blockingSource(matchingSource, sources) != null;
  }

  static String displaySourceName(
    String? serviceName,
    List<LocalSource> sources,
  ) {
    final normalized = normalizeOptionalValue(serviceName);
    if (normalized == null) {
      return '';
    }

    final direct = sourceByServiceName(sources, normalized);
    if (direct == null) {
      return normalized;
    }

    final aliasRoot = aliasRootSource(direct, sources);
    final providerId = normalizeOptionalValue(aliasRoot.providedBySourceId);
    if (providerId != null) {
      final carrier = sourceById(sources, providerId);
      if (carrier != null) {
        return aliasRootSource(carrier, sources).name;
      }
    }
    return aliasRoot.name;
  }

  static int? suspendedAtForShow(LocalShow show, List<LocalSource> sources) {
    final serviceName = normalizeOptionalValue(show.service);
    if (serviceName == null) {
      return null;
    }

    final matchingSource = sourceByServiceName(sources, serviceName);
    return blockingSource(matchingSource, sources)?.suspendedAt;
  }

  static LocalSource? sourceByServiceName(
    List<LocalSource> sources,
    String serviceName,
  ) {
    return sources
        .where(
          (source) => source.name.toLowerCase() == serviceName.toLowerCase(),
        )
        .firstOrNull;
  }

  static LocalSource? sourceById(List<LocalSource> sources, String sourceId) {
    return sources.where((source) => source.id == sourceId).firstOrNull;
  }

  static LocalSource aliasRootSource(
    LocalSource source,
    List<LocalSource> sources, [
    Set<String>? visited,
  ]) {
    final seen = visited ?? <String>{};
    if (seen.contains(source.id)) {
      return source;
    }
    seen.add(source.id);

    final aliasForSourceId = normalizeOptionalValue(source.aliasForSourceId);
    if (aliasForSourceId == null) {
      return source;
    }

    final target = sourceById(sources, aliasForSourceId);
    return target == null ? source : aliasRootSource(target, sources, seen);
  }

  static LocalSource? blockingSource(
    LocalSource? source,
    List<LocalSource> sources, [
    Set<String>? visited,
  ]) {
    if (source == null) {
      return null;
    }

    final seen = visited ?? <String>{};
    if (seen.contains(source.id)) {
      return null;
    }
    seen.add(source.id);

    final aliasForSourceId = normalizeOptionalValue(source.aliasForSourceId);
    if (aliasForSourceId != null) {
      return blockingSource(
        sourceById(sources, aliasForSourceId),
        sources,
        seen,
      );
    }

    if (!source.isActive) {
      return source;
    }

    final providedBySourceId = normalizeOptionalValue(
      source.providedBySourceId,
    );
    if (providedBySourceId != null) {
      return blockingSource(
        sourceById(sources, providedBySourceId),
        sources,
        seen,
      );
    }

    return null;
  }
}
