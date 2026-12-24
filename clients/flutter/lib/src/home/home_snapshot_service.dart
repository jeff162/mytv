// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../device/device_identity_service.dart';
import '../local/local_database.dart';
import '../local/local_models.dart';
import '../security/secure_settings_service.dart';
import '../session/session_bootstrap.dart';
import '../session/session_models.dart';
import '../sync/sync_reset_store.dart';
import 'home_snapshot.dart';

class HomeSnapshotService {
  HomeSnapshotService({
    required this.database,
    required this.bootstrapService,
    required this.secureSettingsService,
  });

  final LocalDatabase database;
  final SessionBootstrapService bootstrapService;
  final SecureSettingsService secureSettingsService;
  static const String usingBrowserTabKey = 'web.usingBrowserTab';

  /// Loads without contacting the server; see
  /// [SessionBootstrapService.offlineSession].
  Future<HomeSnapshot> loadOffline() async {
    return load(sessionOverride: await bootstrapService.offlineSession());
  }

  Future<HomeSnapshot> load({SessionBootstrapResult? sessionOverride}) async {
    await database.initialize();
    final session = sessionOverride ?? await bootstrapService.bootstrap();
    final effectiveProfileId =
        session.activeProfileId ?? 'flutter-demo-profile';
    final profile = session.profiles
        .where((candidate) => candidate.id == effectiveProfileId)
        .firstOrNull;
    final shows = await database.getShows(profileId: effectiveProfileId);
    final sources = await database.getSources(
      profileId: profile?.sourceScopeId ?? effectiveProfileId,
    );
    final ownCounts = await database.getCounts(profileId: effectiveProfileId);
    // The list in use, which may be the household's.
    final counts = LocalEntityCounts(
      shows: ownCounts.shows,
      sources: sources.length,
      recommendations: ownCounts.recommendations,
      contacts: ownCounts.contacts,
      queuedOperations: ownCounts.queuedOperations,
    );
    final recommendations = await database.getRecommendations(
      profileId: effectiveProfileId,
    );
    final contacts = await database.getContacts(profileId: effectiveProfileId);
    final recommenders = await database.getRecommenders(
      profileId: effectiveProfileId,
    );
    final config = await database.getClientConfig();
    final tmdbApiKey = await secureSettingsService.readTmdbApiKey() ?? '';
    final tmdbWatchRegion =
        await database.getSetting('tmdb.watchRegion') ?? 'US';
    final deviceName = await DeviceIdentityService(
      database: database,
    ).getDeviceName();
    final useHouseholdSources = profile?.useHouseholdSources ?? false;
    final searchForMatchesWhenAddingShows = profile?.searchForMatches ?? true;
    final rejectedSyncReport = await _loadRejectedSyncReport(
      effectiveProfileId,
    );
    final keptOnDevice = await SyncResetStore(
      database,
    ).isKeptOnDevice(effectiveProfileId);
    // The household list's held changes are decided here too while the
    // profile shares it.
    final collisionsToDecide =
        await database.countHeldRows(profileId: effectiveProfileId) +
        (profile != null && profile.sharesHouseholdSources
            ? await database.countHeldRows(profileId: householdSourceScopeId)
            : 0);
    final holdsHouseholdList =
        await SyncResetStore(
          database,
        ).householdSourcesGeneration(householdSourceScopeId) !=
        null;
    final householdSourcesInUse =
        profile != null &&
        await SessionBootstrapService.householdSourcesUsedByOthers(
          database,
          profile,
        );
    final usingBrowserTab = await _readBoolSetting(usingBrowserTabKey);

    return HomeSnapshot(
      counts: counts,
      shows: shows,
      sources: sources,
      recommendations: recommendations,
      contacts: contacts,
      recommenders: recommenders,
      config: config,
      tmdbApiKey: tmdbApiKey,
      tmdbWatchRegion: tmdbWatchRegion,
      deviceName: deviceName,
      session: session,
      useHouseholdSources: useHouseholdSources,
      searchForMatchesWhenAddingShows: searchForMatchesWhenAddingShows,
      holdsHouseholdList: holdsHouseholdList,
      householdSourcesInUse: householdSourcesInUse,
      householdSourcesAside: profile?.householdSourcesAside != null,
      rejectedSyncReport: rejectedSyncReport,
      keptOnDevice: keptOnDevice,
      collisionsToDecide: collisionsToDecide,
      usingBrowserTab: usingBrowserTab,
    );
  }

  Future<RejectedSyncReport?> _loadRejectedSyncReport(String profileId) async {
    final countRaw = await database.getSetting(
      'sync.lastRejectedOperations.$profileId.count',
    );
    final count = int.tryParse(countRaw ?? '');
    if (count == null || count <= 0) return null;
    final kind =
        await database.getSetting(
          'sync.lastRejectedOperations.$profileId.kind',
        ) ??
        'syncRejectedOperations';
    final at = int.tryParse(
      await database.getSetting('sync.lastRejectedOperations.$profileId.at') ??
          '',
    );
    final detail = await database.getSetting(
      'sync.lastRejectedOperations.$profileId.detail',
    );
    return RejectedSyncReport(kind: kind, count: count, at: at, detail: detail);
  }

  Future<bool> _readBoolSetting(String key, {bool defaultValue = false}) async {
    final value = await database.getSetting(key);
    if (value == null) return defaultValue;
    return value == '1' || value.toLowerCase() == 'true';
  }
}
