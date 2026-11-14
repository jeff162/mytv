// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_models.dart';
import '../shows/show_payload_helper.dart';
import 'source_helper.dart';

/// The archived caught-up shows to restore when [source] is turned back on:
/// those that depend on it (directly, through an alias, or as a channel it
/// carries) and had something new air while it was off. A port of the
/// web's `getShowsToRestoreOnReactivation`, held to the same `reactivation`
/// section of test/fixtures/show-parity.json.
List<({LocalShow show, NewReleaseBadge badge})> showsToRestoreOnReactivation(
  List<LocalShow> shows,
  List<LocalSource> sources,
  LocalSource source,
) {
  final suspendedSince = source.suspendedAt ?? source.updatedAt;
  return [
    for (final show in shows)
      if (_restoreBadge(show, sources, source, suspendedSince)
          case final badge?)
        (show: show, badge: badge),
  ];
}

NewReleaseBadge? _restoreBadge(
  LocalShow show,
  List<LocalSource> sources,
  LocalSource source,
  int suspendedSince,
) {
  final service = SourceHelper.normalizeOptionalValue(show.service);
  final direct = service == null
      ? null
      : SourceHelper.sourceByServiceName(sources, service);
  if (direct == null ||
      !SourceHelper.dependsOnSource(direct, source.id, sources)) {
    return null;
  }
  if (!(show.isArchived && show.status == 'caught-up')) return null;

  final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
  final badge = ShowPayloadHelper.newReleaseBadge(payload);
  if (badge == null ||
      !ShowPayloadHelper.hasNewContent(payload, since: suspendedSince)) {
    return null;
  }
  return badge;
}

/// The badge on a restored show in the Source Reactivated summary, as the
/// web words it.
String restoreBadgeLabel(LocalShow show, NewReleaseBadge badge) {
  if (badge.type == 'season') {
    final season = badge.season;
    if (season == null) return 'New Season';
    final tmdbData = ShowPayloadHelper.extractTmdbData(
      ShowPayloadHelper.decodeObjectMap(show.rawJson),
    );
    return 'New Season ${ShowPayloadHelper.seasonLabel(tmdbData, season)}';
  }
  final count = badge.count;
  return count != null && count > 0 ? 'New Episodes +$count' : 'New Episodes';
}
