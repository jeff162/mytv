// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_models.dart';
import '../shows/title_identity.dart';

/// What [SourceHelper.elsewhereAvailability] found.
enum ElsewhereKind { streaming, rentOrBuy, notStreaming }

/// [names] are the services streaming it, for [ElsewhereKind.streaming].
typedef ElsewhereAvailability = ({ElsewhereKind kind, List<String> names});

/// The source link rules of the web's `src/lib/sourceGraph.ts`, held to the
/// same results by `test/fixtures/source-rules.json`.
class SourceHelper {
  const SourceHelper._();

  /// [rows] with each after the rows of the list it links to, the order to
  /// send them in: the server checks each change's links against the
  /// sources it has, so a link to one not sent yet would be refused, and an
  /// edit sent early could see a loop the finished list does not have. A
  /// loop of links, which the link checks refuse, goes as it is.
  static List<LocalSource> linkedFirst(List<LocalSource> rows) {
    final inList = {for (final row in rows) row.id};
    final placed = <String>{};
    final waiting = [...rows];
    final ordered = <LocalSource>[];
    bool ready(LocalSource row) => [
      row.aliasForSourceId,
      row.providedBySourceId,
    ].every((id) => id == null || !inList.contains(id) || placed.contains(id));
    while (waiting.isNotEmpty) {
      final next = waiting.firstWhere(ready, orElse: () => waiting.first);
      waiting.remove(next);
      placed.add(next.id);
      ordered.add(next);
    }
    return ordered;
  }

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

  /// Which of the profile's sources a show is on, from the TMDB data stored
  /// with it. The web's `suggestServices` in `src/lib/sourceGraph.ts`
  /// explains the rule; both are held to the same results by
  /// `test/fixtures/service-suggestions.json`.
  static ServiceSuggestions suggestServices(
    Map<String, Object?>? tmdbData,
    List<LocalSource> sources,
  ) {
    final providers = tmdbData?['watch_providers'];
    final candidates = <String>[
      if (providers is Map) ...[
        ...byDisplayPriority(providers['flatrate']),
        ...byDisplayPriority(providers['ads']),
        ...byDisplayPriority(providers['free']),
      ],
      if (tmdbData?['networks'] case final List<dynamic> networks)
        for (final network in networks)
          if (network is Map && network['name'] is String)
            network['name'] as String,
    ].map((name) => name.trim()).where((name) => name.isNotEmpty).toList();

    final sortedSources = [...sources]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final matches = <String>[];
    final seenRoots = <String>{};
    for (final candidate in candidates) {
      final key = candidate.toLowerCase();
      for (final source in sortedSources) {
        final matchesName = source.name.trim().toLowerCase() == key;
        final matchesNetwork =
            source.type == 'ota' &&
            (source.networkName ?? '').trim().toLowerCase() == key;
        if (!matchesName && !matchesNetwork) continue;
        final root = aliasRootSource(source, sources);
        if (!seenRoots.add(root.id)) continue;
        matches.add(root.name);
      }
    }

    return ServiceSuggestions(
      matches: matches,
      hint: matches.isEmpty ? candidates.firstOrNull : null,
    );
  }

  /// Which of the profile's sources a recommendation can be watched on, for
  /// its card and the service Accept gives the show. The web's
  /// `recommendationServices` in `src/lib/sourceGraph.ts` explains the
  /// rule: TMDB decides, and the recommender's own service counts only when
  /// TMDB matched none and it is one of the sources. A movie has none. Both
  /// are held to the same results by
  /// `test/fixtures/recommendation-services.json`.
  static List<String> recommendationServices({
    required MediaType mediaType,
    required String? service,
    required Map<String, Object?>? tmdbData,
    required List<LocalSource> sources,
  }) {
    if (mediaType == MediaType.movie) return const [];
    final matches = suggestServices(tmdbData, sources).matches;
    if (matches.isNotEmpty) return matches;
    final name = normalizeOptionalValue(service);
    final own = name == null ? null : sourceByServiceName(sources, name);
    return own == null ? const [] : [aliasRootSource(own, sources).name];
  }

  /// The web's `elsewhereAvailability`: where a show is available when it
  /// is on none of the profile's sources, for its recommendation card.
  /// `streaming` with the services streaming it (subscription, then
  /// ad-supported, then free, each in TMDB's order, a name once), else
  /// `rentOrBuy`, else `notStreaming`. Null without TMDB data. Held to the
  /// web's results by the `elsewhere` cases in
  /// `test/fixtures/recommendation-services.json`.
  static ElsewhereAvailability? elsewhereAvailability(
    Map<String, Object?>? tmdbData,
  ) {
    if (tmdbData == null) return null;
    final providers = tmdbData['watch_providers'];
    Object? kind(String name) => providers is Map ? providers[name] : null;
    List<String> clean(Iterable<String> names) => [
      for (final name in names)
        if (name.trim().isNotEmpty) name.trim(),
    ];
    final streaming = clean([
      ...byDisplayPriority(kind('flatrate')),
      ...byDisplayPriority(kind('ads')),
      ...byDisplayPriority(kind('free')),
    ]).toSet().toList();
    if (streaming.isNotEmpty) {
      return (kind: ElsewhereKind.streaming, names: streaming);
    }
    final stores = clean([
      ...byDisplayPriority(kind('rent')),
      ...byDisplayPriority(kind('buy')),
    ]);
    return (
      kind: stores.isEmpty
          ? ElsewhereKind.notStreaming
          : ElsewhereKind.rentOrBuy,
      names: const <String>[],
    );
  }

  /// Provider names in TMDB's display priority, ties in TMDB's order, as
  /// the web's `byDisplayPriority`.
  static List<String> byDisplayPriority(Object? providers) {
    if (providers is! List<dynamic>) return const [];
    final entries = providers
        .whereType<Map>()
        .where((provider) => provider['provider_name'] is String)
        .toList();
    int priority(Map provider) {
      final value = provider['display_priority'];
      return value is num ? value.toInt() : 1 << 53;
    }

    // List.sort is not stable, so ties keep TMDB's order by index.
    final indexed = entries.indexed.toList()
      ..sort((a, b) {
        final byPriority = priority(a.$2).compareTo(priority(b.$2));
        return byPriority != 0 ? byPriority : a.$1.compareTo(b.$1);
      });
    return [
      for (final (_, provider) in indexed) provider['provider_name'] as String,
    ];
  }
}

/// What [SourceHelper.suggestServices] found for a show.
class ServiceSuggestions {
  const ServiceSuggestions({required this.matches, required this.hint});

  static const none = ServiceSuggestions(matches: [], hint: null);

  /// The profile's sources the show is on, best first, each named by its
  /// alias root.
  final List<String> matches;

  /// TMDB's own top pick, only when no source matches. Never picked
  /// without the user.
  final String? hint;

  /// The one service worth picking for the user, if there is one.
  String? get single => matches.length == 1 ? matches.single : null;
}
