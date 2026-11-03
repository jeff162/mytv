// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/foundation.dart';

/// One household send waiting for this profile: shows another profile on
/// the household server sent with its Share sheet.
@immutable
class HouseholdInboxItem {
  const HouseholdInboxItem({
    required this.id,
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
      senderName: json['senderName'] as String? ?? '',
      sentAt: (json['sentAt'] as num?)?.toInt() ?? 0,
      shows: [
        if (shows is List)
          for (final show in shows.whereType<Map<String, dynamic>>())
            (
              title: show['title'] as String? ?? '',
              posterUrl: show['posterUrl'] as String?,
            ),
      ],
    );
  }

  final String id;
  final String senderName;

  /// Epoch milliseconds, from the server's clock.
  final int sentAt;

  /// The shows as they are on the sender's profile now. One the sender has
  /// deleted since is left out.
  final List<({String title, String? posterUrl})> shows;
}

/// The household inbox, which lives on the server: the device only shows
/// it while connected and accepts or declines there. What an accept
/// creates comes back through sync. Without a server it is always empty.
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
  });

  final Future<List<Map<String, Object?>>> Function() fetch;

  /// Returns how many recommendations it created.
  final Future<int> Function(String id) accept;
  final Future<void> Function(String id) decline;
  final Future<String?> Function(String key) readSetting;
  final Future<void> Function(String key, String value) writeSetting;

  String? _profileId;
  List<HouseholdInboxItem> _items = const [];
  int _seenUpTo = 0;
  int _generation = 0;

  /// Items with an accept or decline on its way, so a second tap does not
  /// send another.
  final Set<String> _inFlight = {};

  /// The profile the inbox was last loaded for.
  String? get profileId => _profileId;

  List<HouseholdInboxItem> get items => _items;

  /// Sends that arrived after the newest one seen on the Recs page.
  int get unseenCount => _items.where((item) => item.sentAt > _seenUpTo).length;

  static String _seenKey(String profileId) =>
      'recs.householdInboxSeenUpTo.$profileId';

  /// Loads [profileId]'s inbox, or empties it when [available] is false
  /// (no server, offline, or a profile only on this device). A failed load
  /// empties it too, because the device cannot act on it then.
  Future<void> refresh({
    required String? profileId,
    required bool available,
  }) async {
    final generation = ++_generation;
    if (profileId != _profileId) {
      _profileId = profileId;
      _items = const [];
      _seenUpTo = 0;
      notifyListeners();
    }
    if (profileId == null || !available) {
      _setItems(const []);
      return;
    }
    List<HouseholdInboxItem> items;
    int seenUpTo;
    try {
      final rows = await fetch();
      seenUpTo =
          int.tryParse(await readSetting(_seenKey(profileId)) ?? '') ?? 0;
      items = [for (final row in rows) ?HouseholdInboxItem.fromJson(row)];
    } catch (error) {
      debugPrint('Household inbox load failed: $error');
      items = const [];
      seenUpTo = _seenUpTo;
    }
    // A later refresh or profile switch has taken over.
    if (generation != _generation) return;
    _seenUpTo = seenUpTo;
    _setItems(items);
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

  /// Accepts on the server and drops the item. Returns how many
  /// recommendations were created, or null when the item is already being
  /// accepted or declined. Throws when the server refuses.
  Future<int?> acceptItem(HouseholdInboxItem item) async {
    if (!_inFlight.add(item.id)) return null;
    try {
      final count = await accept(item.id);
      _remove(item);
      return count;
    } finally {
      _inFlight.remove(item.id);
    }
  }

  /// Drops the item at once and declines on the server, putting it back if
  /// that fails. Returns false when the item is already being accepted or
  /// declined. Throws when the server refuses.
  Future<bool> declineItem(HouseholdInboxItem item) async {
    if (!_inFlight.add(item.id)) return false;
    final before = _items;
    _remove(item);
    try {
      await decline(item.id);
      return true;
    } catch (_) {
      _setItems(before);
      rethrow;
    } finally {
      _inFlight.remove(item.id);
    }
  }

  void _remove(HouseholdInboxItem item) {
    _setItems([
      for (final other in _items)
        if (other.id != item.id) other,
    ]);
  }

  void _setItems(List<HouseholdInboxItem> items) {
    if (listEquals(items, _items)) return;
    _items = items;
    notifyListeners();
  }
}
