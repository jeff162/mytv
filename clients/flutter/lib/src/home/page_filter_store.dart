// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../shows/page_filter.dart';

/// Each profile's page filter. It is a view preference: kept per profile on
/// this device, remembered across launches, and not synced
/// (_Page filter_ in docs/architecture.md). One setting serves every page, each
/// reading the groups it applies to.
///
/// A profile's filter is read from settings the first time it is asked for,
/// which notifies listeners; until then it reads as no filter.
class PageFilterStore extends ChangeNotifier {
  PageFilterStore({required this.readSetting, required this.writeSetting});

  final Future<String?> Function(String key) readSetting;
  final Future<void> Function(String key, String value) writeSetting;

  final Map<String, PageFilter> _filters = {};
  final Set<String> _loading = {};

  /// Bumped by [forgetAll], so a read started before it is dropped.
  int _generation = 0;

  static String _key(String profileId) => 'pageFilter.$profileId';

  PageFilter filterFor(String profileId) {
    final filter = _filters[profileId];
    if (filter != null) return filter;
    if (_loading.add(profileId)) unawaited(_load(profileId));
    return PageFilter.empty;
  }

  Future<void> _load(String profileId) async {
    final generation = _generation;
    String? raw;
    try {
      raw = await readSetting(_key(profileId));
    } catch (_) {
      // An unreadable setting is no filter; the next change writes it again.
    }
    if (generation != _generation) return;
    _loading.remove(profileId);
    // A change made while the read was in flight wins over what it read.
    if (_filters.containsKey(profileId)) return;
    _filters[profileId] = PageFilter.decode(raw);
    notifyListeners();
  }

  /// Drops what was read, after the device's settings are cleared.
  void forgetAll() {
    _generation++;
    _filters.clear();
    _loading.clear();
    notifyListeners();
  }

  void set(String profileId, PageFilter filter) {
    _filters[profileId] = filter;
    notifyListeners();
    unawaited(writeSetting(_key(profileId), filter.encode()));
  }
}
