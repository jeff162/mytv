// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../contacts/friend_check.dart';
import '../local/local_database.dart';
import '../local/local_models.dart';
import '../shows/show_payload_helper.dart';
import '../shows/title_identity.dart';
import 'household_inbox.dart';
import 'recommendation_mutation_service.dart';
import 'recommender_rows.dart';
import 'share_bundle.dart';

/// How an import treats a show from a friend's code. The server's
/// `classifyIncomingShow` in `server/services/shareImport.ts` follows the
/// same rules.
enum IncomingShowKind {
  /// Already a recommendation (same TMDB title, or the same title) or a
  /// library show (same TMDB title). Skipped. A TMDB title is a media type
  /// and TMDB id together, and a title matches only one of the same media
  /// type (`title_identity.dart`).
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
  }) : _received = List.unmodifiable(received),
       _recommendations = [
         for (final recommendation in recommendations)
           (id: recommendation.id, key: _recommendationKey(recommendation)),
       ],
       _library = [
         for (final show in shows)
           (
             show: show,
             mediaType: ShowPayloadHelper.extractMediaTypeFromShow(show),
             tmdbId: ShowPayloadHelper.extractTmdbIdFromShow(show),
           ),
       ];

  final List<({String id, TitleKey key})> _recommendations;
  final List<({LocalShow show, MediaType mediaType, int? tmdbId})> _library;
  final List<LocalReceivedRecommendation> _received;

  static TitleKey _recommendationKey(LocalRecommendation recommendation) {
    final payload = ShowPayloadHelper.decodeObjectMap(recommendation.rawJson);
    return (
      title: recommendation.title,
      mediaType: ShowPayloadHelper.mediaTypeOf(payload),
      tmdbId: ShowPayloadHelper.asIntValue(payload['tmdbId']),
    );
  }

  String? _recommendationId(ShareBundleShow show) => _recommendations
      .where((row) => isSameTitle(row.key, show.titleKey))
      .firstOrNull
      ?.id;

  LocalShow? _libraryShow(ShareBundleShow show) => _library
      .where(
        (row) => isSameTmdbTitle(
          (mediaType: row.mediaType, tmdbId: row.tmdbId),
          (mediaType: show.mediaType, tmdbId: show.tmdbId),
        ),
      )
      .firstOrNull
      ?.show;

  IncomingShowKind classify(ShareBundleShow show) {
    if (_recommendationId(show) != null || _libraryShow(show) != null) {
      return IncomingShowKind.duplicate;
    }
    // A receipt from before titles were kept has none, so it matches only
    // by TMDB title.
    final receivedBefore = _received.any(
      (row) =>
          row.mediaType == show.mediaType &&
          ((show.tmdbId != null && row.tmdbId == show.tmdbId) ||
              row.title?.trim().toLowerCase() ==
                  show.title.trim().toLowerCase()),
    );
    return receivedBefore
        ? IncomingShowKind.receivedBefore
        : IncomingShowKind.fresh;
  }

  /// What the profile already has that makes [show] a duplicate, for the
  /// household inbox's marks: a library show (by TMDB title) first, then a
  /// recommendation, as the server's `findExistingMatch` checks.
  ExistingShow? existing(ShareBundleShow show) {
    if (_libraryShow(show) case final libraryShow?) {
      return libraryShow.isArchived
          ? ExistingShow.archived
          : ExistingShow.watching;
    }
    return _recommendationId(show) != null ? ExistingShow.recommendation : null;
  }

  /// What a duplicate [show] duplicates, for recording its recommender: the
  /// recommendation it matches, else the library show, as the server's
  /// import looks (`findRecommendationId`, then `findLibraryShowId`).
  ({String kind, String id})? duplicateOf(ShareBundleShow show) {
    if (_recommendationId(show) case final id?) {
      return (kind: 'recommendation', id: id);
    }
    final libraryShow = _libraryShow(show);
    return libraryShow == null ? null : (kind: 'show', id: libraryShow.id);
  }

  /// Counts a show the import just added as recommendation [id], so a later
  /// copy of it in the same code is a duplicate of it, as on the server.
  void addRecommendation(ShareBundleShow show, String id) {
    _recommendations.add((id: id, key: show.titleKey));
  }
}

/// The result of reading a pasted share code.
sealed class ShareImportCheck {
  const ShareImportCheck();
}

/// The code's integrity hash does not match it: it was changed on the way.
class DamagedShareCode extends ShareImportCheck {
  const DamagedShareCode();
}

/// The code is from this profile itself.
class OwnShareCode extends ShareImportCheck {
  const OwnShareCode();
}

/// No friend has the sender's profile id. The import offers to add them from
/// the code.
class UnknownSender extends ShareImportCheck {
  const UnknownSender({required this.profileId, required this.name});

  final String profileId;
  final String name;
}

/// The code holds a title this version cannot read
/// ([UnreadableShareException]).
class UnreadableShareCode extends ShareImportCheck {
  const UnreadableShareCode();
}

/// The code is from a friend; this is what importing it would do.
class ShareImportPreview extends ShareImportCheck {
  const ShareImportPreview({
    required this.contact,
    required this.senderId,
    required this.bundle,
    required this.kinds,
  });

  final LocalContact contact;
  final String senderId;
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
/// server's `POST /api/share/import`: it checks the code arrived intact and
/// is from a friend, records each show as received from that friend, adds the shows
/// that are not duplicates as recommendations, and records the friend as a
/// recommender of each new recommendation and of whatever a duplicate
/// matched. Everything is queued for sync, so an import works offline.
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
  late final RecommenderRows _recommenders = RecommenderRows(
    database: database,
    uuid: _uuid,
  );

  /// Reads [code] (a [ShareCodeBundle]'s JSON) in the server's order: a
  /// damaged code first, then the sender, then the titles.
  Future<ShareImportCheck> check(Map<String, Object?> code) async {
    final senderId = code['senderId'];
    if (!await hasIntactHash(code) ||
        senderId is! String ||
        senderId.isEmpty ||
        code['shows'] is! List) {
      return const DamagedShareCode();
    }
    final profileId = await _profileId();
    if (senderId == profileId) return const OwnShareCode();
    final contact = (await database.getContacts(
      profileId: profileId,
    )).where((contact) => contact.friendProfileId == senderId).firstOrNull;
    final senderName = code['senderName'];
    if (contact == null) {
      return UnknownSender(
        profileId: senderId,
        name: senderName is String && senderName.isNotEmpty
            ? senderName
            : 'A Friend',
      );
    }

    final ShareBundle bundle;
    try {
      bundle = ShareBundle.fromJson(code);
    } on UnreadableShareException {
      return const UnreadableShareCode();
    }

    final context = await _context(profileId, senderId);
    return ShareImportPreview(
      contact: contact,
      senderId: senderId,
      bundle: bundle,
      kinds: [for (final show in bundle.shows) context.classify(show)],
    );
  }

  /// Why a pasted invite's [friendProfileId] can't be added as a friend of
  /// the active profile, or null when it can ([addFriendRefusal]).
  Future<String?> checkFriendInvite(String friendProfileId) async {
    final profileId = await _profileId();
    return addFriendRefusal(
      friendProfileId: friendProfileId,
      ownProfileId: profileId,
      contacts: await database.getContacts(profileId: profileId),
    );
  }

  /// Imports what [preview] described, checking each show again against
  /// the current rows. Returns how many recommendations were added.
  Future<int> import(ShareImportPreview preview) async {
    return _importShows(
      profileId: await _profileId(),
      senderId: preview.senderId,
      contactId: preview.contact.id,
      recommender: preview.contact.name,
      shows: preview.bundle.shows,
    );
  }

  /// Marks each show in [item] with what the active profile already has,
  /// for a private profile, whose lists the server does not see.
  Future<HouseholdInboxItem> markExisting(HouseholdInboxItem item) async {
    final profileId = await _profileId();
    final context = await _context(profileId, item.senderProfileId);
    return item.withShows([
      for (final show in item.shows)
        show.withExisting(context.existing(show.bundleShow)),
    ]);
  }

  /// Accepts a household send on the device, for a private profile, by the
  /// rules the server's accept uses: the sender plays the friend's part,
  /// and the recommender is the friend's name when the sender is a friend
  /// and the sender's profile name otherwise. Everything is queued, as for
  /// a share code. Accepting the same send again adds nothing, because what
  /// the first accept added is now a duplicate.
  Future<HouseholdAcceptResult> importHouseholdSend(
    HouseholdInboxItem item,
  ) async {
    final profileId = await _profileId();
    final contact = (await database.getContacts(profileId: profileId))
        .where((contact) => contact.friendProfileId == item.senderProfileId)
        .firstOrNull;
    final shows = [for (final show in item.shows) show.bundleShow];
    final imported = await _importShows(
      profileId: profileId,
      senderId: item.senderProfileId,
      // The column is required; empty means no contact, as on the server.
      contactId: contact?.id ?? '',
      recommender: contact?.name ?? item.senderName,
      shows: shows,
    );
    return (imported: imported, skipped: shows.length - imported);
  }

  Future<int> _importShows({
    required String profileId,
    required String senderId,
    required String contactId,
    required String recommender,
    required List<ShareBundleShow> shows,
  }) async {
    // One transaction for the whole import: a partial one could not be
    // finished by importing again, which skips what it added as duplicates.
    return database.transaction(() async {
      final context = await _context(profileId, senderId);
      var imported = 0;
      // The sender as a recommender: the friend when they are one, and
      // otherwise the name, as on the server.
      Future<void> recordSender(String parentKind, String parentId) =>
          _recommenders.add(
            profileId: profileId,
            parentKind: parentKind,
            parentId: parentId,
            contactId: contactId.isEmpty ? null : contactId,
            name: recommender,
          );

      for (final show in shows) {
        // Classify before recording this receipt, so the show does not match
        // its own row.
        final kind = context.classify(show);
        await _recordReceived(
          LocalReceivedRecommendation(
            id: _uuid.v4(),
            profileId: profileId,
            contactId: contactId,
            friendProfileId: senderId,
            receivedAt: DateTime.now().millisecondsSinceEpoch,
            mediaType: show.mediaType,
            tmdbId: show.tmdbId,
            title: show.title,
          ),
        );
        if (kind == IncomingShowKind.duplicate) {
          if (context.duplicateOf(show) case (:final kind, :final id)) {
            await recordSender(kind, id);
          }
          continue;
        }

        // Share codes carry no notes.
        final recommendationId = await recommendations.createRecommendation(
          title: show.title,
          service: show.service,
          notes: null,
          mediaType: show.mediaType,
          tmdbId: show.tmdbId,
          // The sender chose the address.
          posterUrl: ShowPayloadHelper.readPosterUrl(show.posterUrl),
        );
        await recordSender('recommendation', recommendationId);
        context.addRecommendation(show, recommendationId);
        imported++;
      }
      return imported;
    });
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
