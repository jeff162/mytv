// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../config/client_config.dart';
import '../local/local_models.dart';
import '../session/session_models.dart';

class HomeSnapshot {
  const HomeSnapshot({
    required this.counts,
    required this.shows,
    required this.sources,
    required this.recommendations,
    required this.contacts,
    this.recommenders = const [],
    required this.config,
    required this.tmdbApiKey,
    required this.tmdbWatchRegion,
    required this.deviceName,
    required this.session,
    required this.useHouseholdSources,
    required this.searchForMatchesWhenAddingShows,
    this.holdsHouseholdList = false,
    this.householdSourcesInUse = false,
    this.householdSourcesAside = false,
    this.rejectedSyncReport,
    this.keptOnDevice = false,
    this.collisionsToDecide = 0,
    this.usingBrowserTab = false,
  });

  final LocalEntityCounts counts;
  final List<LocalShow> shows;
  final List<LocalSource> sources;
  final List<LocalRecommendation> recommendations;
  final List<LocalContact> contacts;

  /// Who recommended each show and recommendation.
  final List<LocalRecommender> recommenders;
  final ClientAppConfig config;
  final String tmdbApiKey;
  final String tmdbWatchRegion;
  final String deviceName;
  final SessionBootstrapResult session;
  final bool useHouseholdSources;
  final bool searchForMatchesWhenAddingShows;

  /// This device holds the household source list, so the active profile
  /// can join or leave it offline.
  final bool holdsHouseholdList;

  /// Whether another profile uses the household source list, as far as this
  /// device knows. A profile on this device alone can join only then.
  final bool householdSourcesInUse;

  /// The household source list the active profile uses is gone, and its user
  /// has yet to say what to do with this device's copy
  /// (`AppProfile.householdSourcesAside`).
  final bool householdSourcesAside;
  final RejectedSyncReport? rejectedSyncReport;

  /// The web build in a browser tab was told to stay there (Use MyTV in this
  /// browser instead), so it opens MyTV rather than the install checklist.
  final bool usingBrowserTab;

  /// The user kept this device's copy of the active profile after a reset,
  /// so it is not syncing with the server.
  final bool keptOnDevice;

  /// How many rows have changes held because they collide with changes
  /// made elsewhere, each waiting for the user to keep this device's
  /// version or use the other (see `sync_collisions.dart`).
  final int collisionsToDecide;
}

/// The latest local changes that were dropped: refused by the server, or
/// replaced by the server copy when the user chose it after a reset.
class RejectedSyncReport {
  const RejectedSyncReport({
    required this.kind,
    required this.count,
    this.at,
    this.detail,
  });

  final String kind;
  final int count;

  /// Epoch milliseconds of the last rejection, when recorded.
  final int? at;

  /// What happened and why, as the user was told
  /// (`LocalSyncService._discardRejectedQueuedOperations`).
  final String? detail;

  /// Whether the user chose the server copy over the changes, rather than
  /// the server refusing them (the kinds `SyncOrchestrator` records).
  bool get chosenByUser =>
      kind == 'reloadedFromServer' ||
      kind == 'householdSourcesReloadedFromServer';
}
