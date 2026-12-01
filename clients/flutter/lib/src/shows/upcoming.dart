// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'show_payload_helper.dart';

/// A season and a date is a new season, a date alone is mid-season or a
/// special, and a season alone is announced.
typedef Upcoming = ({int? season, String? date});

/// What a show's Library and Caught Up cards say is coming. The web's
/// `upcoming.ts` has the rules, and the shared fixture
/// `test/fixtures/show-parity.json` holds both clients to the same result, so
/// change them together.
class UpcomingRules {
  const UpcomingRules._();

  static final _calendarDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// [today] is the local calendar date
  /// (`MovieAvailabilityRules.todayCalendarDate`).
  static Upcoming? upcoming(Map<String, Object?> payload, String today) {
    final status = ShowPayloadHelper.asStringValue(payload['status']) ?? '';
    if (ShowPayloadHelper.asBoolValue(payload['isArchived']) == true &&
        !ShowPayloadHelper.isCompletedArchive(status)) {
      return null;
    }
    final data = ShowPayloadHelper.extractTmdbData(payload);
    if (data == null) return null;
    final seasons = _maps(data['seasons']);
    final next = data['next_episode_to_air'];
    final nextSeason = next is Map ? _number(next, 'season') : null;

    final coming = [
      for (final season in seasons)
        for (final date in _airDates(season))
          (date: date, season: _number(season, 'season') ?? 0),
      if (next is Map)
        for (final date in _dates([next]))
          (date: date, season: nextSeason ?? 0),
    ].where((item) => item.date.compareTo(today) > 0).toList();

    if (coming.isNotEmpty) {
      final date = (coming.map((item) => item.date).toList()..sort()).first;
      final season = coming
          .where((item) => item.date == date && item.season > 0)
          .firstOrNull
          ?.season;
      final listed = seasons
          .where((item) => _number(item, 'season') == season)
          .firstOrNull;
      final known = season == null || listed == null
          ? const <String>[]
          : _dates([..._maps(listed['episodes']), listed]);
      final starts = known.isNotEmpty
          ? known.every((day) => day.compareTo(today) > 0)
          : next is Map &&
                nextSeason == season &&
                _number(next, 'episode') == 1;
      return (season: season != null && starts ? season : null, date: date);
    }

    if (data['status'] == 'Ended' || data['status'] == 'Canceled') return null;
    final current = ShowPayloadHelper.asIntValue(payload['currentSeason']) ?? 1;
    for (final season in seasons) {
      final number = _number(season, 'season') ?? 0;
      if (number <= 0 || number < current) continue;
      final count =
          ShowPayloadHelper.asIntValue(season['episode_count']) ??
          ShowPayloadHelper.asIntValue(season['episodeCount']) ??
          0;
      if (count == 0 ||
          (_maps(season['episodes']).isNotEmpty && _airDates(season).isEmpty)) {
        return (season: number, date: null);
      }
    }
    return null;
  }

  static String? text(Map<String, Object?> payload, String today) {
    final found = upcoming(payload, today);
    if (found == null) return null;
    return [
      if (found.season case final season?)
        ShowPayloadHelper.seasonLabel(
          ShowPayloadHelper.extractTmdbData(payload),
          season,
        ),
      if (found.date case final date?)
        'Coming ${ShowPayloadHelper.formatDate(date)}'
      else
        'Announced',
    ].join(' ');
  }

  static List<Map> _maps(Object? value) =>
      value is List ? value.whereType<Map>().toList() : const [];

  static int? _number(Map item, String kind) =>
      ShowPayloadHelper.asIntValue(item['${kind}_number']) ??
      ShowPayloadHelper.asIntValue(item['${kind}Number']);

  static List<String> _dates(Iterable<Map> items) => [
    for (final item in items)
      if (ShowPayloadHelper.asStringValue(item['air_date']) ??
              ShowPayloadHelper.asStringValue(item['airDate'])
          case final date? when _calendarDate.hasMatch(date))
        date,
  ];

  static List<String> _airDates(Map season) {
    final dates = _dates(_maps(season['episodes']));
    return dates.isNotEmpty ? dates : _dates([season]);
  }
}
