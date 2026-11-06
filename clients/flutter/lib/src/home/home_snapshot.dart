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
    required this.config,
    required this.tmdbApiKey,
    required this.tmdbWatchRegion,
    required this.deviceName,
    required this.session,
    required this.useHouseholdSources,
    required this.searchForMatchesWhenAddingShows,
    this.rejectedSyncReport,
    this.keptOnDevice = false,
  });

  final LocalEntityCounts counts;
  final List<LocalShow> shows;
  final List<LocalSource> sources;
  final List<LocalRecommendation> recommendations;
  final List<LocalContact> contacts;
  final ClientAppConfig config;
  final String tmdbApiKey;
  final String tmdbWatchRegion;
  final String deviceName;
  final SessionBootstrapResult session;
  final bool useHouseholdSources;
  final bool searchForMatchesWhenAddingShows;
  final RejectedSyncReport? rejectedSyncReport;

  /// The user kept this device's copy of the active profile after a reset,
  /// so it is not syncing with the server.
  final bool keptOnDevice;
}

class RejectedSyncReport {
  const RejectedSyncReport({
    required this.kind,
    required this.count,
    required this.reason,
    this.at,
    this.detail,
  });

  final String kind;
  final int count;
  final String reason;

  /// Epoch milliseconds of the last rejection, when recorded.
  final int? at;
  final String? detail;
}
