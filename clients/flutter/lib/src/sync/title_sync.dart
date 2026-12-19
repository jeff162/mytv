// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// A profile's titles between this device and the server, apart from its
// changes: they are TMDB's data, not edits (ADR-027). The server's side is
// `server/services/titleSync.ts`.
//
// - One sync reads which titles the server has for the profile and how old
//   each copy is, sends those this device holds newer, and takes those the
//   server does, by the rule both share (`local/title_freshness.dart`).
// - Sending comes before the profile's rows are read from the server. A movie
//   the sent details show has become available is then marked so by the
//   server, for every device.
// - Taking comes after the rows are stored, because a title is kept only for
//   rows that use it.
// - Each batch is stored as it arrives, so a sync cut short goes on from
//   there next time.

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../local/title_freshness.dart';
import '../shows/fetched_titles.dart';
import '../shows/title_identity.dart';
import 'sync_client.dart';
import 'sync_types.dart';

class TitleSync {
  TitleSync({
    required this.database,
    required this.syncClient,
    required this.profileId,
    required this.device,
  });

  final LocalDatabase database;
  final SyncClient syncClient;
  final String profileId;

  /// This device, as a keeper of titles.
  final TitleHolder device;

  /// How many titles one request carries. A show's details are tens of
  /// kilobytes.
  @visibleForTesting
  static const batchSize = 25;

  ServerTitleIndex? _index;

  Future<ServerTitleIndex> _readIndex() async =>
      _index ??= await syncClient.fetchTitleIndex();

  /// Sends the titles this device holds newer than the server. Returns
  /// whether the server took any.
  Future<bool> sendNewer() async {
    final index = await _readIndex();
    final held = await database.getTitleCopies();
    final newer = [
      for (final entry in index.titles)
        if (held[_key(entry.id)] case final copy?
            when isNewerCopy(copy, entry.copy, index.server))
          entry.id,
    ];
    var taken = false;
    for (final batch in _batches(newer)) {
      final send = <String, LocalTitle>{
        for (final id in batch)
          _key(id): ?await database.usedTitle(id.mediaType, id.tmdbId),
      };
      final answer = await syncClient.exchangeTitles(
        send: send.values.toList(),
      );
      for (final (:id, :fetchedAt) in answer.stored) {
        final sent = send[_key(id)];
        if (sent == null) continue;
        taken = true;
        _serverCopies[_key(id)] = TitleCopy(
          hasDetails: sent.copy.hasDetails,
          hasPoster: sent.copy.hasPoster,
          watchRegion: sent.watchRegion,
          fetchedAt: fetchedAt,
        );
        // The server counts a fetch dated ahead of its clock as now. Both
        // then date the copy alike, unless it was fetched again meanwhile.
        if (fetchedAt != sent.fetchedAt) {
          await database.redateTitle(sent, fetchedAt: fetchedAt);
        }
      }
    }
    return taken;
  }

  /// The server's copies as [sendNewer] left them, where it changed them.
  final _serverCopies = <String, TitleCopy>{};

  TitleCopy _serverCopy(ServerTitleEntry entry) =>
      _serverCopies[_key(entry.id)] ?? entry.copy;

  /// The titles this device keeps its own copy of, by [tmdbTitleKey]: the
  /// server's is another one and not newer. What the server works out from
  /// its copy does not hold for them.
  Future<Set<String>> ownTitles() async {
    final index = await _readIndex();
    final held = await database.getTitleCopies();
    return {
      for (final entry in index.titles)
        if (held[_key(entry.id)] case final copy?
            when copy.fetchedAt != _serverCopy(entry).fetchedAt &&
                !isNewerCopy(_serverCopy(entry), copy, device))
          _key(entry.id),
    };
  }

  /// Takes the titles the server holds newer than this device.
  Future<void> takeNewer() async {
    await for (final titles in _newerOnServer()) {
      await store(titles);
    }
  }

  /// The titles [takeNewer] would take, for a caller that stores them
  /// ([store]) together with the rows that use them.
  Future<List<ServerTitle>> downloadNewer() async => [
    await for (final titles in _newerOnServer()) ...titles,
  ];

  Future<void> store(List<ServerTitle> titles) async {
    for (final title in titles) {
      await storeServerTitle(
        database,
        title,
        device: device,
        profileId: profileId,
      );
    }
  }

  Stream<List<ServerTitle>> _newerOnServer() async* {
    final index = await _readIndex();
    final held = await database.getTitleCopies();
    final newer = [
      for (final entry in index.titles)
        if (isNewerCopy(_serverCopy(entry), held[_key(entry.id)], device))
          entry.id,
    ];
    for (final batch in _batches(newer)) {
      yield (await syncClient.exchangeTitles(want: batch)).titles;
    }
  }

  static String _key(TitleId id) => tmdbTitleKey(id.mediaType, id.tmdbId)!;

  static Iterable<List<TitleId>> _batches(List<TitleId> ids) sync* {
    for (var start = 0; start < ids.length; start += batchSize) {
      yield ids.skip(start).take(batchSize).toList();
    }
  }
}
