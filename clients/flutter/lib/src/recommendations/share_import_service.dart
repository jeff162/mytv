// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../shows/show_payload_helper.dart';
import 'recommendation_mutation_service.dart';
import 'share_bundle.dart';

/// How an import treats a show from a friend's code. The server's
/// `classifyIncomingShow` in `server/routes/share.ts` follows the same rules.
enum IncomingShowKind {
  /// Already a recommendation (same TMDB id or title) or a library show (same
  /// TMDB id). Skipped.
  duplicate,

  /// This friend sent it before. Imported again, because a re-send is a
  /// deliberate nudge, and the preview says so.
  receivedBefore,

  /// Imported.
  fresh,
}

/// The local rows an incoming show is checked against.
class IncomingShowContext {
  IncomingShowContext({
    required List<LocalRecommendation> recommendations,
    required List<LocalShow> shows,
    required List<LocalReceivedRecommendation> received,
  }) : _recommendations = [
         for (final recommendation in recommendations)
           (
             tmdbId: ShowPayloadHelper.asIntValue(
               ShowPayloadHelper.decodeObjectMap(
                 recommendation.rawJson,
               )['tmdbId'],
             ),
             title: recommendation.title.toLowerCase(),
           ),
       ],
       _libraryTmdbIds = {
         for (final show in shows)
           ?ShowPayloadHelper.extractTmdbIdFromShow(show),
       },
       _received = [
         for (final row in received)
           (tmdbId: row.tmdbId, title: row.title?.toLowerCase()),
       ];

  final List<({int? tmdbId, String title})> _recommendations;
  final Set<int> _libraryTmdbIds;
  final List<({int? tmdbId, String? title})> _received;

  IncomingShowKind classify(ShareBundleShow show) {
    final tmdbId = show.tmdbId;
    final title = show.title.toLowerCase();
    final isRecommendation = _recommendations.any(
      (row) => (tmdbId != null && row.tmdbId == tmdbId) || row.title == title,
    );
    if (isRecommendation ||
        (tmdbId != null && _libraryTmdbIds.contains(tmdbId))) {
      return IncomingShowKind.duplicate;
    }
    final receivedBefore = _received.any(
      (row) => (tmdbId != null && row.tmdbId == tmdbId) || row.title == title,
    );
    return receivedBefore
        ? IncomingShowKind.receivedBefore
        : IncomingShowKind.fresh;
  }

  /// Counts a show the import just added, so a later copy of it in the same
  /// code is a duplicate, as on the server.
  void addRecommendation(ShareBundleShow show) {
    _recommendations.add((
      tmdbId: show.tmdbId,
      title: show.title.toLowerCase(),
    ));
  }
}

/// The result of opening a pasted share code.
sealed class ShareImportCheck {
  const ShareImportCheck();
}

/// No friend has the sender's profile id. The web offers to add them.
class UnknownSender extends ShareImportCheck {
  const UnknownSender({required this.profileId, required this.name});

  final String profileId;
  final String name;
}

/// The sender is a friend, but none of the stored secrets opens the code.
class SecretMismatch extends ShareImportCheck {
  const SecretMismatch();
}

/// The code opened; this is what importing it would do.
class ShareImportPreview extends ShareImportCheck {
  const ShareImportPreview({
    required this.contact,
    required this.envelope,
    required this.bundle,
    required this.kinds,
  });

  final LocalContact contact;
  final ShareEnvelope envelope;
  final ShareBundle bundle;

  /// One per show in [bundle], in order.
  final List<IncomingShowKind> kinds;

  /// The friend's name as this profile saved it, which the server also uses.
  String get from => contact.name;

  int get freshCount => _count(IncomingShowKind.fresh);
  int get receivedBeforeCount => _count(IncomingShowKind.receivedBefore);
  int get duplicateCount => _count(IncomingShowKind.duplicate);

  int _count(IncomingShowKind kind) => kinds.where((k) => k == kind).length;
}

/// Imports friends' share codes on the device, the local-first port of the
/// server's `POST /api/share/import`: it opens the code with the friends'
/// secrets, records each show as received from that friend, and adds the
/// shows that are not duplicates as recommendations. Everything is queued
/// for sync, so an import works offline.
class ShareImportService {
  ShareImportService({
    required this.database,
    required this.recommendations,
    required this.profileIdProvider,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  final LocalDatabase database;
  final RecommendationMutationService recommendations;
  final Future<String?> Function() profileIdProvider;
  final Uuid _uuid;

  Future<ShareImportCheck> check(ShareEnvelope envelope) async {
    final profileId = await _profileId();
    final contacts = await database.getContacts(profileId: profileId);
    final contact = contacts
        .where((contact) => contact.friendProfileId == envelope.senderId)
        .firstOrNull;
    if (contact == null) {
      return UnknownSender(
        profileId: envelope.senderId,
        name: envelope.senderName.isEmpty ? 'A Friend' : envelope.senderName,
      );
    }

    final ShareBundle bundle;
    try {
      bundle = await decryptShareBundle(
        envelope,
        secrets: [for (final contact in contacts) ?contact.secret],
      );
    } on ShareDecryptException {
      return const SecretMismatch();
    }

    final context = await _context(profileId, envelope.senderId);
    return ShareImportPreview(
      contact: contact,
      envelope: envelope,
      bundle: bundle,
      kinds: [for (final show in bundle.shows) context.classify(show)],
    );
  }

  /// Imports what [preview] described, checking each show again against
  /// the current rows. Returns how many recommendations were added.
  Future<int> import(ShareImportPreview preview) async {
    final profileId = await _profileId();
    final senderId = preview.envelope.senderId;
    final context = await _context(profileId, senderId);
    var imported = 0;

    for (final show in preview.bundle.shows) {
      // Classify before recording this receipt, so the show does not match
      // its own row.
      final kind = context.classify(show);
      await _recordReceived(
        LocalReceivedRecommendation(
          id: _uuid.v4(),
          profileId: profileId,
          contactId: preview.contact.id,
          friendProfileId: senderId,
          receivedAt: DateTime.now().millisecondsSinceEpoch,
          tmdbId: show.tmdbId,
          title: show.title,
        ),
      );
      if (kind == IncomingShowKind.duplicate) continue;

      // Share codes carry no notes.
      await recommendations.createRecommendation(
        title: show.title,
        recommender: preview.contact.name,
        service: show.service,
        notes: null,
        tmdbId: show.tmdbId,
        posterUrl: show.posterUrl,
      );
      context.addRecommendation(show);
      imported++;
    }
    return imported;
  }

  Future<void> _recordReceived(LocalReceivedRecommendation received) async {
    await database.insertReceivedRecommendation(received);
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: received.profileId,
        entityType: 'received',
        entityId: received.id,
        action: 'create',
        payloadJson: jsonEncode(received.toRow()),
        createdAt: received.receivedAt,
      ),
    );
  }

  Future<IncomingShowContext> _context(
    String profileId,
    String senderId,
  ) async {
    return IncomingShowContext(
      recommendations: await database.getRecommendations(profileId: profileId),
      shows: await database.getShows(profileId: profileId),
      received: await database.getReceivedRecommendations(
        profileId: profileId,
        friendProfileId: senderId,
      ),
    );
  }

  Future<String> _profileId() async =>
      await profileIdProvider() ?? 'flutter-demo-profile';
}

/// The counts in an import preview as phrases, like the web's
/// `importPreviewParts` and `joinPhrases`: "1 new, 1 sent before and 1
/// duplicate", leaving out the empty ones, or "0 new" when all are.
String describeImportCounts(ShareImportPreview preview) {
  final parts = [
    if (preview.freshCount > 0) '${preview.freshCount} new',
    if (preview.receivedBeforeCount > 0)
      '${preview.receivedBeforeCount} sent before',
    if (preview.duplicateCount > 0) '${preview.duplicateCount} duplicate',
  ];
  if (parts.isEmpty) return '0 new';
  if (parts.length == 1) return parts.single;
  return '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
}
