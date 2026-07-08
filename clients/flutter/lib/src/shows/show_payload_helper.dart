// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import '../local/local_models.dart';
import '../tmdb/tmdb_models.dart';

class ShowPayloadHelper {
  const ShowPayloadHelper._();

  static Map<String, Object?> decodeObjectMap(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) {
      return <String, Object?>{};
    }

    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map<String, dynamic>) {
        return decoded.cast<String, Object?>();
      }
      if (decoded is Map) {
        return decoded.cast<String, Object?>();
      }
    } catch (_) {
      return <String, Object?>{};
    }

    return <String, Object?>{};
  }

  static int? asIntValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static String? asStringValue(Object? value) {
    if (value == null) return null;
    final text = value.toString().trim();
    if (text.isEmpty) {
      return null;
    }
    return text;
  }

  static Map<String, Object?>? extractTmdbData(Map<String, Object?> payload) {
    final tmdbData = payload['tmdbData'];
    if (tmdbData is Map<String, dynamic>) {
      return tmdbData.cast<String, Object?>();
    }
    if (tmdbData is Map) {
      return tmdbData.cast<String, Object?>();
    }
    return null;
  }

  static int? extractTmdbIdFromShow(LocalShow show) {
    final payload = decodeObjectMap(show.rawJson);
    return asIntValue(payload['tmdbId']) ??
        asIntValue(extractTmdbData(payload)?['id']);
  }

  static int? estimateEpisodesRemaining(
    Map<String, Object?>? tmdbData,
    int currentSeason,
    int currentEpisode,
  ) {
    if (tmdbData == null) {
      return null;
    }

    final seasonsValue = tmdbData['seasons'];
    if (seasonsValue is! List<dynamic>) {
      return null;
    }

    final now = DateTime.now();
    var aired = 0;
    var watched = 0;

    for (final season in seasonsValue.whereType<Map>()) {
      final seasonMap = season.cast<String, Object?>();
      final seasonNumber =
          asIntValue(seasonMap['season_number']) ??
          asIntValue(seasonMap['seasonNumber']);
      if (seasonNumber == null) {
        continue;
      }

      final episodeCount =
          asIntValue(seasonMap['episode_count']) ??
          asIntValue(seasonMap['episodeCount']) ??
          0;
      final airDateText =
          asStringValue(seasonMap['air_date']) ??
          asStringValue(seasonMap['airDate']);
      final airDate = airDateText == null
          ? null
          : DateTime.tryParse(airDateText);
      final hasAired = airDate == null || !airDate.isAfter(now);
      if (!hasAired) {
        continue;
      }

      aired += episodeCount;
      if (seasonNumber < currentSeason) {
        watched += episodeCount;
      } else if (seasonNumber == currentSeason) {
        watched += currentEpisode.clamp(0, episodeCount);
      }
    }

    return (aired - watched).clamp(0, aired);
  }

  static bool hasAiredSeasonData(Map<String, Object?>? tmdbData) {
    if (tmdbData == null) return true;
    final seasonsValue = tmdbData['seasons'];
    if (seasonsValue is! List<dynamic>) return false;

    final now = DateTime.now();
    return seasonsValue.whereType<Map>().any((season) {
      final seasonMap = season.cast<String, Object?>();
      final seasonNumber =
          asIntValue(seasonMap['season_number']) ??
          asIntValue(seasonMap['seasonNumber']) ??
          0;
      if (seasonNumber <= 0) return false;
      final airDateText =
          asStringValue(seasonMap['air_date']) ??
          asStringValue(seasonMap['airDate']);
      final airDate = airDateText == null
          ? null
          : DateTime.tryParse(airDateText);
      return airDate != null && !airDate.isAfter(now);
    });
  }

  static String? nextEpisodeLabel(Map<String, Object?> payload) {
    final tmdbData = extractTmdbData(payload);
    var nextSeason = asIntValue(payload['currentSeason']) ?? 1;
    var nextEpisode = (asIntValue(payload['currentEpisode']) ?? 0) + 1;

    final seasonsValue = tmdbData?['seasons'];
    if (seasonsValue is List<dynamic>) {
      final currentSeasonData = _seasonByNumber(seasonsValue, nextSeason);
      final episodeCount =
          asIntValue(currentSeasonData?['episode_count']) ??
          asIntValue(currentSeasonData?['episodeCount']) ??
          0;
      if (currentSeasonData != null &&
          episodeCount > 0 &&
          nextEpisode > episodeCount) {
        final nextSeasonData = _seasonByNumber(seasonsValue, nextSeason + 1);
        final nextSeasonEpisodeCount =
            asIntValue(nextSeasonData?['episode_count']) ??
            asIntValue(nextSeasonData?['episodeCount']) ??
            0;
        if (nextSeasonData != null && nextSeasonEpisodeCount > 0) {
          nextSeason += 1;
          nextEpisode = 1;
        } else {
          return null;
        }
      } else if (currentSeasonData != null && episodeCount == 0) {
        nextEpisode = 1;
      }
    }

    return 'S$nextSeason E$nextEpisode';
  }

  static Map<String, Object?> watchedProgressUpdates(
    Map<String, Object?> payload, {
    required String watchedAt,
  }) {
    final tmdbData = extractTmdbData(payload);
    var nextSeason = asIntValue(payload['currentSeason']) ?? 1;
    var nextEpisode = (asIntValue(payload['currentEpisode']) ?? 0) + 1;
    var nextStatus = 'watching';

    final seasonsValue = tmdbData?['seasons'];
    if (seasonsValue is List<dynamic>) {
      final currentSeasonData = _seasonByNumber(seasonsValue, nextSeason);
      final episodeCount =
          asIntValue(currentSeasonData?['episode_count']) ??
          asIntValue(currentSeasonData?['episodeCount']) ??
          0;
      if (currentSeasonData != null &&
          episodeCount > 0 &&
          nextEpisode >= episodeCount) {
        final nextSeasonData = _seasonByNumber(seasonsValue, nextSeason + 1);
        final nextSeasonEpisodeCount =
            asIntValue(nextSeasonData?['episode_count']) ??
            asIntValue(nextSeasonData?['episodeCount']) ??
            0;
        if (nextSeasonData != null && nextSeasonEpisodeCount > 0) {
          nextSeason += 1;
          nextEpisode = 0;
        } else {
          nextStatus = 'caught-up';
        }
      }
    }

    return {
      'currentSeason': nextSeason,
      'currentEpisode': nextEpisode,
      'status': nextStatus,
      'isArchived': false,
      'lastWatchedAt': watchedAt,
    };
  }

  static DateTime sortDate(Map<String, Object?> payload, String updatedAt) {
    final rawDate =
        asStringValue(payload['lastWatchedAt']) ??
        asStringValue(payload['createdAt']) ??
        updatedAt;
    return DateTime.tryParse(rawDate)?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }

  static Map<String, Object?>? _seasonByNumber(
    List<dynamic> seasons,
    int seasonNumber,
  ) {
    for (final season in seasons.whereType<Map>()) {
      final seasonMap = season.cast<String, Object?>();
      final candidate =
          asIntValue(seasonMap['season_number']) ??
          asIntValue(seasonMap['seasonNumber']);
      if (candidate == seasonNumber) return seasonMap;
    }
    return null;
  }

  static Map<String, Object?> buildShowPayload({
    required String id,
    required String profileId,
    required String title,
    required String? service,
    required String status,
    required bool isArchived,
    required String updatedAt,
    required Map<String, Object?> existingPayload,
    TmdbShowBundle? tmdbBundle,
    Map<String, Object?> payloadUpdates = const <String, Object?>{},
  }) {
    final payload = <String, Object?>{...existingPayload};
    final tmdbData = tmdbBundle?.rawDetails ?? extractTmdbData(payload);
    final currentSeason = asIntValue(payload['currentSeason']) ?? 1;
    final currentEpisode = asIntValue(payload['currentEpisode']) ?? 0;

    payload['id'] = id;
    payload['profileId'] = profileId;
    payload['title'] = title;
    payload['service'] = service;
    payload['status'] = status;
    payload['isArchived'] = isArchived;
    payload['updatedAt'] = updatedAt;
    payload['currentSeason'] = currentSeason;
    payload['currentEpisode'] = currentEpisode;

    if (tmdbBundle != null) {
      payload['tmdbId'] = tmdbBundle.tmdbId;
      payload['posterUrl'] = tmdbBundle.posterUrl;
      payload['tmdbData'] = tmdbBundle.rawDetails;
      payload['totalSeasons'] = asIntValue(
        tmdbBundle.rawDetails['number_of_seasons'],
      );
      payload['totalEpisodes'] = asIntValue(
        tmdbBundle.rawDetails['number_of_episodes'],
      );
      payload['nextEpisodeReleaseDate'] = asStringValue(
        (tmdbBundle.rawDetails['next_episode_to_air'] as Map?)?['air_date'],
      );
      payload['lastAiredDate'] = asStringValue(
        (tmdbBundle.rawDetails['last_episode_to_air'] as Map?)?['air_date'],
      );
    }

    payload.addAll(payloadUpdates);

    final remaining = estimateEpisodesRemaining(
      tmdbData,
      asIntValue(payload['currentSeason']) ?? currentSeason,
      asIntValue(payload['currentEpisode']) ?? currentEpisode,
    );
    if (remaining != null) {
      payload['episodesRemaining'] = remaining;
    }

    return payload;
  }
}
