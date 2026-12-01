// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../shows/title_identity.dart';
import 'share_bundle.dart';

/// What the profile already has that makes a show in a household send a
/// duplicate, which the accept skips. The server decides, with the same
/// rule the accept uses, except for a private profile, whose lists only
/// its device has ([IncomingShowContext.existing]).
enum ExistingShow {
  watching('Already in Library'),
  archived('Already Watched'),
  recommendation('Already in Recs');

  const ExistingShow(this.label);

  final String label;

  String get jsonValue => name;

  static ExistingShow? fromJson(Object? value) => switch (value) {
    'watching' => watching,
    'archived' => archived,
    'recommendation' => recommendation,
    _ => null,
  };
}

/// A show in a household send, as the sender sent it.
@immutable
class HouseholdInboxShow {
  const HouseholdInboxShow({
    required this.title,
    required this.mediaType,
    this.service,
    this.tmdbId,
    this.posterUrl,
    this.existing,
  });

  final String title;
  final MediaType mediaType;
  final String? service;
  final int? tmdbId;
  final String? posterUrl;
  final ExistingShow? existing;

  /// The show as a share code would carry it, for importing on the device.
  ShareBundleShow get bundleShow => ShareBundleShow(
    title: title,
    mediaType: mediaType,
    service: service,
    tmdbId: tmdbId,
    posterUrl: posterUrl,
  );

  HouseholdInboxShow withExisting(ExistingShow? existing) => HouseholdInboxShow(
    title: title,
    mediaType: mediaType,
    service: service,
    tmdbId: tmdbId,
    posterUrl: posterUrl,
    existing: existing,
  );

  @override
  bool operator ==(Object other) =>
      other is HouseholdInboxShow &&
      other.title == title &&
      other.mediaType == mediaType &&
      other.service == service &&
      other.tmdbId == tmdbId &&
      other.posterUrl == posterUrl &&
      other.existing == existing;

  @override
  int get hashCode =>
      Object.hash(title, mediaType, service, tmdbId, posterUrl, existing);
}

/// What accepting a household send did.
typedef HouseholdAcceptResult = ({int imported, int skipped});

/// The message after an accept. The web's `pendingAcceptMessage` says the
/// same.
String householdAcceptMessage(HouseholdAcceptResult result) {
  final (:imported, :skipped) = result;
  final accepted = '$imported recommendation${imported == 1 ? '' : 's'}';
  if (skipped == 0) return 'Accepted $accepted!';
  if (imported == 0) return 'Nothing new: you already have all of these.';
  return 'Accepted $accepted. Skipped $skipped you already have.';
}

/// Why accepting or declining a household send failed. The web's
/// `pendingActionError` says the same. [reason] is the server's message
/// when it refused.
String householdActionError(
  String action,
  Object error, {
  required String reason,
}) {
  if (error is HouseholdInboxUnreachable) {
    final verb = '${action[0].toUpperCase()}${action.substring(1)}';
    return "Can't reach the MyTV server. $verb again when you're connected.";
  }
  return 'Failed to $action: $reason';
}

/// One household send waiting for this profile: shows another profile on
/// the household server sent with its Share sheet.
@immutable
class HouseholdInboxItem {
  const HouseholdInboxItem({
    required this.id,
    this.senderProfileId = '',
    required this.senderName,
    required this.sentAt,
    required this.shows,
  });

  /// Reads a row of `GET /api/share/inbox`. Returns null for a row without
  /// an id.
  static HouseholdInboxItem? fromJson(Map<String, Object?> json) {
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final shows = json['shows'];
    return HouseholdInboxItem(
      id: id,
      senderProfileId: json['senderProfileId'] as String? ?? '',
      senderName: json['senderName'] as String? ?? '',
      sentAt: (json['sentAt'] as num?)?.toInt() ?? 0,
      shows: [
        if (shows is List)
          for (final show in shows.whereType<Map<String, dynamic>>())
            HouseholdInboxShow(
              title: show['title'] as String? ?? '',
              // The server only takes sends whose media types it reads.
              mediaType: readMediaType(show['mediaType']) ?? MediaType.tv,
              service: show['service'] as String?,
              tmdbId: (show['tmdbId'] as num?)?.toInt(),
              posterUrl: show['posterUrl'] as String?,
              existing: ExistingShow.fromJson(show['existing']),
            ),
      ],
    );
  }

  final String id;

  /// The sender's profile id, which a private profile's import records the
  /// shows as received from, as the server's accept does.
  final String senderProfileId;
  final String senderName;

  /// Epoch milliseconds, from the server's clock.
  final int sentAt;

  /// The shows as the sender sent them.
  final List<HouseholdInboxShow> shows;

  HouseholdInboxItem withShows(List<HouseholdInboxShow> shows) =>
      HouseholdInboxItem(
        id: id,
        senderProfileId: senderProfileId,
        senderName: senderName,
        sentAt: sentAt,
        shows: shows,
      );

  /// The shape [fromJson] reads, for the copy kept for offline use.
  Map<String, Object?> toJson() => {
    'id': id,
    'senderProfileId': senderProfileId,
    'senderName': senderName,
    'sentAt': sentAt,
    'shows': [
      for (final show in shows)
        {
          'title': show.title,
          'mediaType': show.mediaType.name,
          'service': show.service,
          'tmdbId': show.tmdbId,
          'posterUrl': show.posterUrl,
          'existing': show.existing?.jsonValue,
        },
    ],
  };
}

/// Whether the household inbox can be loaded and acted on.
enum HouseholdInboxAccess {
  /// No server, a profile waiting to join it, or a copy kept after a reset,
  /// which does not sync: there is no inbox.
  none,

  /// Connected to the server.
  online,

  /// The server is set up but cannot be reached right now.
  offline,
}

/// Thrown by [HouseholdInbox.acceptItem] and [HouseholdInbox.declineItem]
/// when the server cannot be reached, as opposed to the server refusing.
class HouseholdInboxUnreachable implements Exception {
  const HouseholdInboxUnreachable(this.cause);

  final Object cause;

  @override
  String toString() => 'Household server unreachable: $cause';
}

/// The household inbox, which lives on the server: accepting and declining
/// happen there, so only while connected. What an accept creates comes
/// back through sync, except for a private profile, whose [accept] imports
/// on the device and then tells the server. See [HouseholdInboxAccess.none]
/// for when there is no inbox.
///
/// It keeps the last list loaded for each profile, so while the server is
/// unreachable it can still show the sends waiting, to act on once
/// connected again. That copy can be stale: a send handled from another
/// device stays until the next load.
///
/// It also keeps, per profile, the newest send the user has seen, so the
/// Recs tab can mark sends that arrived since the last visit, like the web.
class HouseholdInbox extends ChangeNotifier {
  HouseholdInbox({
    required this.fetch,
    required this.accept,
    required this.decline,
    required this.readSetting,
    required this.writeSetting,
    required this.isUnreachableError,
  });

  final Future<List<Map<String, Object?>>> Function() fetch;
  final Future<HouseholdAcceptResult> Function(HouseholdInboxItem item) accept;
  final Future<void> Function(String id) decline;
  final Future<String?> Function(String key) readSetting;
  final Future<void> Function(String key, String value) writeSetting;

  /// Whether an error from [fetch], [accept] or [decline] means the server
  /// could not be reached, rather than that it refused.
  final bool Function(Object error) isUnreachableError;

  String? _profileId;
  List<HouseholdInboxItem> _items = const [];
  bool _offline = false;
  int _seenUpTo = 0;
  int _generation = 0;

  /// Items with an accept or decline on its way, so a second tap does not
  /// send another.
  final Set<String> _inFlight = {};

  /// The profile the inbox was last loaded for.
  String? get profileId => _profileId;

  List<HouseholdInboxItem> get items => _items;

  /// True while [items] is the saved copy because the server cannot be
  /// reached. Accept and decline wait for the connection then.
  bool get offline => _offline;

  /// Sends that arrived after the newest one seen on the Recs page.
  int get unseenCount => _items.where((item) => item.sentAt > _seenUpTo).length;

  static String _seenKey(String profileId) =>
      'recs.householdInboxSeenUpTo.$profileId';

  static String _savedKey(String profileId) => 'recs.householdInbox.$profileId';

  /// Loads [profileId]'s inbox: from the server when [access] is online,
  /// falling back to the saved copy if that fails; from the saved copy when
  /// offline; and empty when there is no inbox.
  Future<void> refresh({
    required String? profileId,
    required HouseholdInboxAccess access,
  }) async {
    final generation = ++_generation;
    if (profileId != _profileId) {
      _profileId = profileId;
      _items = const [];
      _offline = false;
      _seenUpTo = 0;
      notifyListeners();
    }
    if (profileId == null || access == HouseholdInboxAccess.none) {
      _apply(items: const [], offline: false);
      return;
    }

    List<HouseholdInboxItem>? items;
    if (access == HouseholdInboxAccess.online) {
      try {
        items = _parse(await fetch());
      } catch (error) {
        debugPrint('Household inbox load failed: $error');
      }
    }
    final offline = items == null;
    items ??= await _readSaved(profileId);
    final seenUpTo =
        int.tryParse(await readSetting(_seenKey(profileId)) ?? '') ?? 0;
    // A later refresh or profile switch has taken over.
    if (generation != _generation) return;
    _seenUpTo = seenUpTo;
    _apply(items: items, offline: offline);
    if (!offline) await _save();
  }

  /// Whether the inbox is out of step with [access] for [profileId], so a
  /// [refresh] is due: another profile, an inbox that should be gone, one
  /// still offering actions while offline, or one still offline once the
  /// server is back. Lets every reload of the app's data keep the inbox in
  /// step without fetching it each time.
  bool needsRefresh({
    required String? profileId,
    required HouseholdInboxAccess access,
  }) {
    if (profileId != _profileId) return true;
    return switch (access) {
      HouseholdInboxAccess.none => _items.isNotEmpty || _offline,
      HouseholdInboxAccess.offline => !_offline,
      HouseholdInboxAccess.online => _offline,
    };
  }

  /// Called on opening the Recs page.
  Future<void> markSeen() async {
    final profileId = _profileId;
    if (profileId == null || unseenCount == 0) return;
    _seenUpTo = _items
        .map((item) => item.sentAt)
        .reduce((a, b) => a > b ? a : b);
    notifyListeners();
    await writeSetting(_seenKey(profileId), '$_seenUpTo');
  }

  /// Accepts on the server and drops the item. Returns null when the item
  /// is already being accepted or declined. Throws
  /// [HouseholdInboxUnreachable] when the server cannot be reached, keeping
  /// the item, and the server's error when it refuses.
  Future<HouseholdAcceptResult?> acceptItem(HouseholdInboxItem item) async {
    if (!_inFlight.add(item.id)) return null;
    try {
      final result = await _onServer(() => accept(item));
      _remove(item);
      return result;
    } finally {
      _inFlight.remove(item.id);
    }
  }

  /// Drops the item at once and declines on the server, putting it back if
  /// that fails. Returns false when the item is already being accepted or
  /// declined. Throws like [acceptItem].
  Future<bool> declineItem(HouseholdInboxItem item) async {
    if (!_inFlight.add(item.id)) return false;
    final before = _items;
    _remove(item);
    try {
      await _onServer(() => decline(item.id));
      return true;
    } catch (_) {
      _apply(items: before, offline: _offline);
      unawaited(_save());
      rethrow;
    } finally {
      _inFlight.remove(item.id);
    }
  }

  /// Runs [action] on the server, marking the inbox offline when the server
  /// cannot be reached so the page stops offering actions.
  Future<T> _onServer<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (error) {
      if (!isUnreachableError(error)) rethrow;
      _apply(items: _items, offline: true);
      throw HouseholdInboxUnreachable(error);
    }
  }

  List<HouseholdInboxItem> _parse(List<Map<String, Object?>> rows) => [
    for (final row in rows) ?HouseholdInboxItem.fromJson(row),
  ];

  Future<List<HouseholdInboxItem>> _readSaved(String profileId) async {
    final saved = await readSetting(_savedKey(profileId));
    if (saved == null) return const [];
    try {
      final decoded = jsonDecode(saved);
      if (decoded is! List) return const [];
      return _parse([
        for (final row in decoded.whereType<Map<String, dynamic>>())
          row.cast<String, Object?>(),
      ]);
    } on FormatException {
      return const [];
    }
  }

  Future<void> _save() async {
    final profileId = _profileId;
    if (profileId == null) return;
    await writeSetting(
      _savedKey(profileId),
      jsonEncode([for (final item in _items) item.toJson()]),
    );
  }

  void _remove(HouseholdInboxItem item) {
    _apply(
      items: [
        for (final other in _items)
          if (other.id != item.id) other,
      ],
      offline: _offline,
    );
    unawaited(_save());
  }

  void _apply({
    required List<HouseholdInboxItem> items,
    required bool offline,
  }) {
    if (listEquals(items, _items) && offline == _offline) return;
    _items = items;
    _offline = offline;
    notifyListeners();
  }
}
