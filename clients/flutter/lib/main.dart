// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'src/config/client_config.dart';
import 'src/config/config_precedence_service.dart';
import 'src/contacts/friend_network_sheet.dart';
import 'src/generated/app_metadata.dart';
import 'src/generated/shared_messages.dart';
import 'src/contacts/contact_mutation_service.dart';
import 'src/backup/backup_export.dart';
import 'src/backup/backup_import.dart';
import 'src/device/browser.dart';
import 'src/device/device_identity_service.dart';
import 'src/device/native_share.dart';
import 'src/discovery/server_discovery_service.dart';
import 'src/home/home_snapshot.dart';
import 'src/https/certificate_hint.dart';
import 'src/https/certificate_panel_page.dart';
import 'src/https/device_setup_dialog.dart';
import 'src/https/install_checklist.dart';
import 'src/https/server_certificate.dart';
import 'src/home/home_snapshot_service.dart';
import 'src/home/library_tab_content.dart';
import 'src/home/list_controls_bar.dart';
import 'src/shows/show_status.dart';
import 'src/shows/list_controls.dart';
import 'src/home/page_filter_sheet.dart';
import 'src/home/page_filter_store.dart';
import 'src/home/reload_spinner_timing.dart';
import 'src/home/recs_tab_content.dart';
import 'src/home/watch_now_tab_content.dart';
import 'src/legal/mytv_legal.dart';
import 'src/local/local_database.dart';
import 'src/local/local_models.dart';
import 'src/local/title_freshness.dart';
import 'src/recommendations/add_recommendation_form.dart';
import 'src/recommendations/household_inbox.dart';
import 'src/recommendations/share_import_service.dart';
import 'src/recommendations/recommendation_details_filler.dart';
import 'src/recommendations/recommendation_mutation_service.dart';
import 'src/recommendations/recommended_by_field.dart';
import 'src/recommendations/recommender_rows.dart';
import 'src/recommendations/sent_record.dart';
import 'src/recommendations/service_choice_dialog.dart';
import 'src/recommendations/share_bundle.dart';
import 'src/recommendations/share_sheet.dart';
import 'src/scheduler/task_error_policy.dart';
import 'src/scheduler/scheduler_service.dart';
import 'src/security/secure_settings_service.dart';
import 'src/server/server_connection_service.dart';
import 'src/server/sync_banner.dart';
import 'src/server/sync_collision_dialog.dart';
import 'src/server/sync_reset_dialog.dart';
import 'src/shows/library_ordering.dart';
import 'src/shows/page_filter.dart';
import 'src/theme/mytv_theme.dart';
import 'src/theme/toast_stack.dart';
import 'src/shows/add_show_dialog.dart';
import 'src/shows/find_on_tmdb_dialog.dart';
import 'src/sources/household_sources_service.dart';
import 'src/shows/show_dialogs.dart';
import 'src/shows/update_progress_dialog.dart';
import 'src/shows/show_mutation_service.dart';
import 'src/shows/show_payload_helper.dart';
import 'src/shows/title_identity.dart';
import 'src/shows/title_refresh.dart';
import 'src/sources/source_edit_sheet.dart';
import 'src/sources/source_helper.dart';
import 'src/sources/sources_page.dart';
import 'src/sources/source_mutation_service.dart';
import 'src/settings/device_settings_dialogs.dart';
import 'src/settings/storage_risk_page.dart';
import 'src/settings/device_settings_service.dart';
import 'src/settings/local_configuration_page.dart';
import 'src/settings/manage_data_page.dart';
import 'src/settings/settings_tab.dart';
import 'src/session/local_profile_dialogs.dart';
import 'src/session/profile_avatar.dart';
import 'src/session/profile_editor_dialog.dart';
import 'src/session/profile_setup_content.dart';
import 'src/session/session_bootstrap.dart';
import 'src/session/session_models.dart';
import 'src/session/session_profile_service.dart';
import 'src/sync/opportunistic_sync_service.dart';
import 'src/sync/sync_client.dart';
import 'src/sync/sync_failure_message.dart';
import 'src/sync/sync_collisions.dart';
import 'src/sync/sync_orchestrator.dart';
import 'src/sync/sync_types.dart';
import 'src/tmdb/tmdb_models.dart';
import 'src/tmdb/tmdb_key_provisioning_service.dart';
import 'src/tmdb/tmdb_service.dart';
import 'src/update/web_build.dart';
import 'src/update/release_check.dart';
import 'src/update/web_build_update.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerMyTvLicense();
  runApp(const MyTvApp());
}

class MyTvApp extends StatefulWidget {
  const MyTvApp({super.key});

  @override
  State<MyTvApp> createState() => _MyTvAppState();
}

class _MyTvAppState extends State<MyTvApp> {
  final ToastController _toasts = ToastController();

  @override
  void dispose() {
    _toasts.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MyTV',
      theme: buildMyTvTheme(),
      darkTheme: buildMyTvDarkTheme(defaultTargetPlatform),
      themeMode: ThemeMode.system,
      // Toasts sit above the navigator, so a message shows over every
      // screen, page and dialog, not only the home screen.
      builder: (context, child) =>
          ToastLayer(controller: _toasts, child: child!),
      home: _HomeScreen(toasts: _toasts),
    );
  }
}

class _HomeScreen extends StatefulWidget {
  const _HomeScreen({required this.toasts});

  final ToastController toasts;

  @override
  State<_HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<_HomeScreen> with WidgetsBindingObserver {
  static const _watchedSyncDebounceDelay = Duration(milliseconds: 500);

  /// How long Accept waits for a recommendation's TMDB details before
  /// creating the show without them. The web waits on the server the same
  /// way; past this the TMDB refresh fills the details in later.
  static const _acceptTmdbWait = Duration(seconds: 5);

  final _serverUrlController = TextEditingController();
  final _deviceNameController = TextEditingController();
  final _tmdbApiKeyController = TextEditingController();
  final _tmdbWatchRegionController = TextEditingController();
  late final DeviceIdentityService _deviceIdentityService;
  late final SchedulerService _schedulerService;
  late final SecureSettingsService _secureSettingsService;
  late final DeviceSettingsService _deviceSettingsService;
  late final ServerDiscoveryService _serverDiscoveryService;
  late final ServerConnectionService _serverConnectionService;
  late final ShowMutationService _showMutationService;
  late final RecommendationMutationService _recommendationMutationService;
  late final ShareImportService _shareImportService;
  late final ContactMutationService _contactMutationService;
  final _recommenderRows = RecommenderRows(database: LocalDatabase.instance);
  late final SourceMutationService _sourceMutationService;
  late final SessionProfileService _sessionProfileService;
  late final SyncOrchestrator _syncOrchestrator;
  late final OpportunisticSyncService _opportunisticSyncService;
  late final TmdbService _tmdbService;
  late final TitleRefresh _titleRefresh;
  late final RecommendationDetailsFiller _recommendationDetails;
  late final HouseholdInbox _householdInbox;
  late final PageFilterStore _pageFilters;
  WatchNowView _watchNowView = WatchNowView.available;
  final Map<SortList, ListSort> _listSorts = {};
  ({String? profileId, String text}) _search = (profileId: null, text: '');
  late final WebBuildUpdate _webBuildUpdate;
  late final ReleaseCheck _releaseCheck;
  HomeSnapshotService? _homeSnapshotService;
  SessionBootstrapService? _bootstrapService;
  late Future<HomeSnapshot> _snapshotFuture;
  bool _evaluateScheduledTasksAgain = false;

  /// Counts pulls to refresh: each starts a new visit for the held layouts.
  int _visit = 0;

  /// The profile last loaded, to notice a switch.
  String? _loadedProfileId;
  HomeSnapshot? _lastSnapshot;
  // Whether the screen on display is profile setup. A reload keeps it
  // until fresh data decides otherwise; see the snapshot builder.
  bool _showingProfileSetup = false;
  final ReloadSpinnerTiming _reloadSpinner = ReloadSpinnerTiming();
  Timer? _reloadSpinnerTimer;
  int _reloadGeneration = 0;
  late final Future<String> _deviceIdFuture;
  String? _activeProfileId;
  bool _useMdnsDiscovery = true;
  bool _savingConfig = false;
  bool _isResettingDevice = false;
  bool _isDeletingData = false;
  bool _isSyncing = false;
  // Whether the browser promised to keep the web build's storage; always
  // true natively, and null until the browser answers.
  bool? _storageKept;
  // What the configured server says about its HTTPS (`_checkServerHttps`),
  // and the server address it was asked of: its Caddy's certificate, which
  // the certificate panel offers, and the web build's HTTPS address, which
  // Settings shows as a QR code. Each is null when there is none.
  ServerCertificate? _serverCertificate;
  String? _deviceSetupAddress;
  String? _serverBuild;
  String? _httpsAskedOf;
  // The server address the two above are the answer for, so the install
  // checklist waits for an answer rather than showing its steps without the
  // certificate's, then adding them.
  String? _httpsAnsweredFor;
  // Use MyTV in this browser instead, chosen on the install checklist, until
  // the snapshot that remembers it arrives.
  bool _usingBrowserTab = false;
  bool _refreshingShowData = false;
  bool _exporting = false;
  bool _importing = false;
  bool _showRefreshSpinner = false;
  bool _evaluatingScheduledTasks = false;
  bool _discoveringServers = false;
  int _selectedTabIndex = 0;
  LibraryState _libraryState = LibraryState.wantToWatch;
  Set<String>? _libraryShareSelection;
  bool _hasHydratedUiFromSnapshot = false;
  List<DiscoveredServer> _discoveredServers = const [];
  ToastController get _toasts => widget.toasts;

  /// Bumped after each rebuild of the home screen, so a page pushed over
  /// it rebuilds from current state rather than keeping the values it was
  /// opened with (see [_pushLivePage]).
  final ValueNotifier<int> _homeRebuilt = ValueNotifier(0);
  bool _homeRebuiltPending = false;

  void _hydrateUiFromSnapshot(HomeSnapshot data) {
    if (_hasHydratedUiFromSnapshot) {
      return;
    }

    _serverUrlController.text = data.config.serverBaseUrl;
    _deviceNameController.text = data.deviceName;
    _useMdnsDiscovery = data.config.useMdnsDiscovery;
    _tmdbApiKeyController.text = data.tmdbApiKey;
    _tmdbWatchRegionController.text = data.tmdbWatchRegion;
    _activeProfileId = data.session.activeProfileId;
    _hasHydratedUiFromSnapshot = true;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _deviceIdentityService = DeviceIdentityService(
      database: LocalDatabase.instance,
    );
    _schedulerService = SchedulerService(database: LocalDatabase.instance);
    _secureSettingsService = SecureSettingsService();
    _serverDiscoveryService = const ServerDiscoveryService();
    _serverConnectionService = ServerConnectionService(
      database: LocalDatabase.instance,
      discoveryService: _serverDiscoveryService,
      onServerChanged: _offerServerSwitch,
    );
    _serverConnectionService.protocolMismatch.addListener(
      _onProtocolMismatchChanged,
    );
    _deviceSettingsService = DeviceSettingsService(
      database: LocalDatabase.instance,
      secureSettings: _secureSettingsService,
      schedulerService: _schedulerService,
      serverConnectionService: _serverConnectionService,
    );
    _syncOrchestrator = SyncOrchestrator(
      database: LocalDatabase.instance,
      deviceIdProvider: () => _deviceIdFuture,
      profileIdProvider: _getStoredActiveProfileId,
      onProfileRemovedFromServer: _handleProfileRemovedFromServer,
      // Nothing to say, as the profile is another device's now, unless it
      // was this device's until the web app gave it away.
      onProfileTakenLocalElsewhere: (profile) async {
        if (!mounted) return;
        final deviceId = await _deviceIdFuture;
        if (!mounted) return;
        if (profile.ownerKind == 'device' &&
            profile.ownerDeviceId == deviceId) {
          _announceProfileGivenAway(
            ProfileGivenAway(profile, takenLocal: true),
          );
        }
        _refreshSnapshot(
          updateState: () {
            if (_activeProfileId == profile.id) _activeProfileId = null;
          },
        );
      },
      onResetPending: _handleSyncResetPending,
      // A change the server refused is gone from this device, so the user
      // is told rather than left to find it in Local Configuration.
      onChangesRefused: (detail) {
        if (mounted) _showMessage(detail);
      },
      onProfileJoinedServer: (profile, serverName) {
        _showMessage('${profile.name} joined $serverName.');
        _refreshSnapshot();
      },
      onProfileJoinRefused: (profile, serverName, reason) {
        _showMessage(
          "Couldn't add ${profile.name} to $serverName: $reason. It's kept "
          'on this device only. To change this, edit the profile and choose '
          'Sync with server.',
        );
        _refreshSnapshot();
      },
      onHouseholdSourcesUnavailable: (profile) {
        _showMessage(
          'No profile uses the household source list any more, so '
          '${profile.name} is back to its own sources.',
        );
        _refreshSnapshot();
      },
      titleHolderProvider: () async => TitleHolder(
        watchRegion: await _tmdbService.watchRegion(),
        asksTmdb: await _tmdbService.isConfigured(),
      ),
      serverConnectionService: _serverConnectionService,
    );
    _opportunisticSyncService = OpportunisticSyncService(
      synchronize: _performSyncNow,
      onBackgroundFailure: (error) => _showMessage(describeSyncFailure(error)),
    );
    _tmdbService = TmdbService(secureSettings: _secureSettingsService);
    _titleRefresh = TitleRefresh(
      database: LocalDatabase.instance,
      tmdbService: _tmdbService,
    );
    _recommendationDetails = RecommendationDetailsFiller(
      fill: (recommendation) => _recommendationMutationService.fillTmdbDetails(
        recommendation,
        _tmdbService.fetchTitleDetails,
      ),
      onFilled: _refreshSnapshot,
    );
    _showMutationService = ShowMutationService(
      database: LocalDatabase.instance,
      tmdbService: _tmdbService,
      profileIdProvider: _getStoredActiveProfileId,
    );
    _recommendationMutationService = RecommendationMutationService(
      database: LocalDatabase.instance,
      profileIdProvider: _getStoredActiveProfileId,
    );
    _shareImportService = ShareImportService(
      database: LocalDatabase.instance,
      recommendations: _recommendationMutationService,
      profileIdProvider: _getStoredActiveProfileId,
    );
    _contactMutationService = ContactMutationService(
      database: LocalDatabase.instance,
      profileIdProvider: _getStoredActiveProfileId,
    );
    _sourceMutationService = SourceMutationService(
      database: LocalDatabase.instance,
      profileIdProvider: _getStoredActiveProfileId,
    );
    _householdInbox = HouseholdInbox(
      fetch: _fetchHouseholdInbox,
      accept: _acceptHouseholdSend,
      decline: (id) =>
          _withSyncClient((client) => client.declineHouseholdInboxItem(id)),
      readSetting: LocalDatabase.instance.getSetting,
      writeSetting: (key, value) =>
          LocalDatabase.instance.setSetting(key: key, value: value),
      isUnreachableError: TaskErrorPolicy.isLikelyOfflineError,
    )..addListener(_onHouseholdInboxChanged);
    _pageFilters = PageFilterStore(
      readSetting: LocalDatabase.instance.getSetting,
      writeSetting: (key, value) =>
          LocalDatabase.instance.setSetting(key: key, value: value),
    )..addListener(_onPageFiltersChanged);
    _sessionProfileService = SessionProfileService(
      bootstrapServiceProvider: () => _bootstrapService!,
    );
    _webBuildUpdate = WebBuildUpdate(
      runningId: myTvWebBuildId,
      fetchServed: fetchServedBuild,
      reload: reloadToServedBuild,
    )..addListener(_onWebBuildUpdateChanged);
    unawaited(_webBuildUpdate.check());
    _releaseCheck = ReleaseCheck(
      runningVersion: myTvProductVersion,
      server: ReleaseCheckServer(_serverConnectionService),
      fetchLatest: fetchLatestRelease,
      readSetting: LocalDatabase.instance.getSetting,
      writeSetting: (key, value) =>
          LocalDatabase.instance.setSetting(key: key, value: value),
    )..addListener(_onReleaseCheckChanged);
    unawaited(_requestPersistentStorage());
    unawaited(_loadWatchNowView());
    unawaited(_loadLibraryState());
    unawaited(_loadListSorts());
    _deviceIdFuture = _deviceIdentityService.getOrCreateDeviceId();
    _snapshotFuture = _initializeAndLoad();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // The device may be on another network now, or the server replaced
      // while the app was away, so settle it again. Reloading online does
      // that whatever the active profile is: a private one's sync never
      // reaches the server, which left the connected dot as it was.
      _serverConnectionService.forget();
      if (_homeSnapshotService != null) _refreshSnapshot();
      _evaluateScheduledTasks();
      _requestOpportunisticSync();
      // A Home Screen app is mostly resumed rather than started, so a new
      // build is looked for here too.
      unawaited(_webBuildUpdate.check());
      unawaited(_releaseCheck.refresh());
      _httpsAskedOf = null;
    }
  }

  Future<HomeSnapshot> _initializeAndLoad() async {
    await LocalDatabase.instance.initialize();
    await _secureSettingsService.migrateLegacyTmdbApiKeyFromDatabase(
      LocalDatabase.instance,
    );

    // Bootstrap config with precedence rules (app_settings > env fallback > defaults)
    final configPrecedenceService = ConfigPrecedenceService(
      database: LocalDatabase.instance,
      serverConnectionService: _serverConnectionService,
    );
    await configPrecedenceService.bootstrapConfig();

    _bootstrapService = SessionBootstrapService(
      database: LocalDatabase.instance,
      discoveryService: _serverDiscoveryService,
      serverConnectionService: _serverConnectionService,
    );
    _homeSnapshotService = HomeSnapshotService(
      database: LocalDatabase.instance,
      bootstrapService: _bootstrapService!,
      secureSettingsService: _secureSettingsService,
    );

    // Ensure standard scheduler tasks exist
    await _schedulerService.ensureStandardTasks();
    unawaited(_evaluateScheduledTasks());
    unawaited(_refreshDiscoveredServers());

    final data = await _loadSnapshot();
    _noteServerReachability(data);
    _announceProfilesKeptOnDevice(data);
    _announceProfilesGivenAway(data);
    _offerServerSwitch(data.session.serverIdentityChange);
    unawaited(_copyTmdbKeyIfMissing(data));
    unawaited(_refreshHouseholdInbox(data));
    // After the load, which is what learns the server on a first start.
    unawaited(_releaseCheck.refresh());
    return data;
  }

  /// Whether the last loaded screen reached the server; null before the
  /// first load.
  bool? _serverReachable;

  /// A load that finds the server reachable when the last one did not (or
  /// at startup) requests a sync, so the connected dot and syncing switch
  /// on together. Otherwise changes made offline wait for the next edit,
  /// resume or Sync, while the dot says the device is connected. Syncing
  /// whether or not anything is queued here, because the server may have
  /// changes for this device.
  void _noteServerReachability(HomeSnapshot data) {
    final reachable = data.session.instanceId.isNotEmpty;
    final cameBack = reachable && _serverReachable != true;
    _serverReachable = reachable;
    if (cameBack) {
      _requestOpportunisticSync();
      unawaited(_releaseCheck.refresh());
    }
  }

  Future<void> _evaluateScheduledTasks() async {
    if (_evaluatingScheduledTasks) {
      // Asked during a run, for a profile that run may not have looked at.
      _evaluateScheduledTasksAgain = true;
      return;
    }

    _evaluatingScheduledTasks = true;
    try {
      final dueTasks = await _schedulerService.getDueTasks();
      for (final task in dueTasks) {
        try {
          switch (task.id) {
            case 'sync':
              await _handleSyncTask();
              break;
            case 'date-rollover':
              _handleDateRolloverTask();
              break;
          }
          await _schedulerService.markTaskComplete(task.id);
        } catch (e) {
          // Reduce offline log noise by backing off retries for network failures.
          if (TaskErrorPolicy.isLikelyOfflineError(e)) {
            final retryDelay = TaskErrorPolicy.retryDelayForTask(task.id);
            await _schedulerService.deferTask(task.id, retryDelay: retryDelay);
            debugPrint(
              'Scheduled task ${task.id} deferred for ${retryDelay.inMinutes}m after network failure: $e',
            );
            continue;
          }

          // Log but don't crash if a task fails
          debugPrint('Scheduled task ${task.id} failed: $e');
        }
      }
      await _refreshTitlesOutOfDate();
    } finally {
      _evaluatingScheduledTasks = false;
      if (_evaluateScheduledTasksAgain) {
        _evaluateScheduledTasksAgain = false;
        if (mounted) unawaited(_evaluateScheduledTasks());
      }
    }
  }

  void _scheduleUiHydration(HomeSnapshot data) {
    if (_hasHydratedUiFromSnapshot || !mounted) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _hasHydratedUiFromSnapshot) {
        return;
      }

      setState(() {
        _hydrateUiFromSnapshot(data);
      });
    });
  }

  Future<void> _handleSyncTask() async {
    if (!await _hasStoredActiveProfile()) {
      return;
    }
    try {
      await _opportunisticSyncService.runNow();
    } catch (error) {
      _opportunisticSyncService.reportFailure(error);
      rethrow;
    }
  }

  void _handleDateRolloverTask() {
    _refreshSnapshot();
  }

  /// Brings the active profile's titles that are out of date up to date. A
  /// failure is only logged: `TitleRefresh` waits before it is due again.
  Future<void> _refreshTitlesOutOfDate() async {
    final profileId = await _getStoredActiveProfileId();
    if (profileId == null || profileId.isEmpty) return;
    try {
      if (!await _titleRefresh.isDue(profileId)) return;
      await _refreshTitles(profileId);
    } catch (error) {
      debugPrint('Title refresh failed: $error');
    }
  }

  /// Fetches [profileId]'s titles from TMDB after a sync, so the ones the
  /// server or another device has fetched are not asked for again, and
  /// requests another sync to send what this device fetched.
  Future<void> _refreshTitles(String profileId, {bool all = false}) async {
    try {
      await _opportunisticSyncService.runNow();
    } catch (error) {
      debugPrint('Sync before the title refresh failed: $error');
      _opportunisticSyncService.reportFailure(error);
    }
    try {
      if (await _titleRefresh.refresh(profileId, all: all) > 0) {
        _requestOpportunisticSync();
      }
    } finally {
      // Also for the titles stored before a failure.
      _refreshSnapshot();
    }
  }

  /// The Settings header's Refresh, as on the web: fetches the latest TMDB
  /// details (air dates) for the library now.
  Future<void> _refreshShowDataNow() async {
    if (_refreshingShowData) return;
    // Without a key the refresh does nothing, so saying it worked would be
    // wrong. The web refreshes through the server, which has its own key.
    if (!await _tmdbService.isConfigured()) {
      _showMessage(
        'Add a TMDB API key in Local Configuration to refresh show data.',
      );
      return;
    }

    final spinner = ReloadSpinnerTiming()..start();
    setState(() => _refreshingShowData = true);
    final spinnerTimer = Timer(spinner.showAfter, () {
      if (!mounted || !_refreshingShowData) return;
      spinner.markShown();
      setState(() => _showRefreshSpinner = true);
    });

    String message;
    try {
      final profileId = await _getStoredActiveProfileId();
      if (profileId != null && profileId.isNotEmpty) {
        await _refreshTitles(profileId, all: true);
      }
      message = 'Watchlist updated with latest air dates!';
    } catch (e) {
      message = TaskErrorPolicy.isLikelyOfflineError(e)
          ? 'You are currently offline. Cannot refresh.'
          : 'Refresh failed. Check your internet connection.';
    }

    spinnerTimer.cancel();
    final remaining = spinner.remainingVisible;
    if (remaining > Duration.zero) await Future<void>.delayed(remaining);
    if (!mounted) return;
    setState(() {
      _refreshingShowData = false;
      _showRefreshSpinner = false;
    });
    _showMessage(message);
  }

  Future<String?> _getStoredActiveProfileId() async {
    return LocalDatabase.instance.getSetting('session.activeProfileId');
  }

  Future<bool> _hasStoredActiveProfile() async {
    final activeProfileId = await _getStoredActiveProfileId();
    return activeProfileId != null && activeProfileId.isNotEmpty;
  }

  void _handleProfileRemovedFromServer(AppProfile profile) {
    _announceProfileKeptOnDevice(
      profile,
      _lastSnapshot?.session.serverName ?? 'the server',
    );
    _refreshSnapshot();
  }

  void _announceProfilesKeptOnDevice(HomeSnapshot data) {
    for (final profile in data.session.profilesRemovedFromServer) {
      _announceProfileKeptOnDevice(profile, data.session.serverName);
    }
  }

  void _announceProfilesGivenAway(HomeSnapshot data) {
    data.session.profilesGivenAway.forEach(_announceProfileGivenAway);
  }

  void _announceProfileGivenAway(ProfileGivenAway given) {
    final name = given.profile.name;
    if (given.takenLocal) {
      _showMessage(
        '$name now belongs to another device, which made it Local to device, '
        "so it's no longer on this device.",
      );
      return;
    }
    if (given.profile.ownerKind != 'device') {
      _showMessage(
        '$name is now an unowned server profile and no longer belongs to '
        'this device.',
      );
      return;
    }
    final ownerName = given.profile.ownerDeviceName?.trim() ?? '';
    final owner = ownerName.isEmpty ? 'another device' : ownerName;
    _showMessage('$name now belongs to $owner instead of this device.');
  }

  void _announceProfileKeptOnDevice(AppProfile profile, String serverName) {
    _showMessage(
      "${profile.name} isn't on $serverName, so it's kept on this device "
      'only. To change this, edit the profile and choose Sync with server.',
    );
  }

  /// Only one reset prompt at a time: syncs that run while it is open find
  /// the same reset and would ask again.
  bool _resetPromptOpen = false;

  /// Whether the held collisions are being reviewed, so a second tap on
  /// the banner does not open them twice.
  bool _reviewingCollisions = false;

  /// A server that speaks another protocol refuses everything, so its
  /// banner wins over the rest, which can't be settled until it is fixed.
  /// A profile kept apart after a reset is not syncing at all, so its
  /// banner wins over held collisions, which wait until it syncs again. So
  /// does the question about a household source list that is gone, which only
  /// a profile that syncs nothing else can have.
  /// All need the user to act on their data, so they win over a newer
  /// build, which waits behind them, and a new release waits behind that.
  Widget? _syncBanner(HomeSnapshot data) {
    final protocolBanner = _protocolMismatchBanner();
    if (protocolBanner != null) return protocolBanner;
    if (data.keptOnDevice) {
      return SyncBanner(
        message: "This profile isn't syncing · Tap to reload",
        onTap: () => unawaited(_offerReloadOfKeptProfile()),
      );
    }
    if (data.householdSourcesAside) {
      return SyncBanner(
        message: 'Household Sources is gone · Tap to choose',
        onTap: () {
          final profile = _activeProfile(data);
          if (profile != null) unawaited(_askAboutHouseholdCopy(profile));
        },
      );
    }
    final count = data.collisionsToDecide;
    if (count == 0) return _webBuildBanner() ?? _releaseBanner();
    return SyncBanner(
      message: count == 1
          ? '1 change needs your choice'
          : '$count changes need your choice',
      onTap: () => unawaited(_reviewHeldCollisions()),
    );
  }

  /// Opens the held collisions one at a time, oldest first, until the user
  /// closes one without choosing or none is left. Each choice is local:
  /// it rewrites or drops the held changes, and the sync it requests
  /// sends what was kept.
  Future<void> _reviewHeldCollisions() async {
    if (!mounted || _reviewingCollisions) return;
    _reviewingCollisions = true;
    try {
      while (mounted) {
        final rows = await _syncOrchestrator.heldRows();
        if (rows.isEmpty || !mounted) break;
        final sources = {
          for (final source in _lastSnapshot?.sources ?? const <LocalSource>[])
            source.id: source.name,
        };
        final decided = await showSyncCollisionDialog(
          context: context,
          row: rows.first,
          sourceName: (id) => sources[id],
          onChoose: (choice) => _resolveHeldCollision(rows.first, choice),
        );
        if (!decided) break;
      }
    } finally {
      _reviewingCollisions = false;
    }
    _refreshSnapshot();
  }

  Future<bool> _resolveHeldCollision(
    HeldRow row,
    SyncCollisionChoice choice,
  ) async {
    try {
      switch (choice) {
        case SyncCollisionChoice.keepThisDevice:
          await _syncOrchestrator.keepThisDevicesVersion(row);
        case SyncCollisionChoice.useOther:
          await _syncOrchestrator.useOtherVersion(row);
      }
    } catch (e) {
      debugPrint('Resolving a sync collision failed: $e');
      _showMessage("Couldn't save your choice. Try again.");
      return false;
    }
    _requestOpportunisticSync();
    return true;
  }

  /// A server the user chose to stay offline from in this run, so reloads
  /// do not ask again. The next start asks again.
  String? _declinedServerIdentity;

  /// Asks whether to switch to [change], the server now at the saved
  /// address, found by loading the session or by a request that the
  /// connection refused to send there.
  void _offerServerSwitch(ServerIdentityChange? change) {
    if (change == null || change.instanceId == _declinedServerIdentity) {
      return;
    }
    unawaited(_askToSwitchServer(change, switchTo: _switchToChangedServer));
  }

  Future<void> _askToSwitchServer(
    ServerIdentityChange change, {
    required Future<bool> Function() switchTo,
  }) async {
    if (!mounted || _resetPromptOpen) return;
    _resetPromptOpen = true;
    try {
      await showSyncResetDialog(
        context: context,
        prompt: SyncResetPrompt.serverChanged,
        serverName: change.serverName,
        unsyncedChanges: 0,
        onChoose: (choice) async {
          if (choice == SyncResetChoice.server) return switchTo();
          _declinedServerIdentity = change.instanceId;
          return true;
        },
      );
    } finally {
      _resetPromptOpen = false;
    }
  }

  /// Connects to the server now at the saved address, letting go of the one
  /// this device last synced with (see
  /// `SessionBootstrapService.connectToConfiguredServer`).
  Future<bool> _switchToChangedServer() async {
    try {
      final session = await _bootstrapService!.connectToConfiguredServer(
        allowServerIdentityChange: true,
      );
      if (!mounted) return true;
      setState(() {
        _activeProfileId = session.activeProfileId;
        _hasHydratedUiFromSnapshot = false;
        _snapshotFuture = _reloadSnapshot(
          () => _homeSnapshotService!.load(sessionOverride: session),
        );
      });
      _requestOpportunisticSync();
      return true;
    } on Object catch (error) {
      final config = await _serverConnectionService.stableConfig();
      _showMessage(_serverConnectErrorMessage(error, config.serverBaseUrl));
      return false;
    }
  }

  void _handleSyncResetPending(PendingSyncReset reset) {
    if (reset.profileId != _activeProfileId) return;
    final prompt = switch (reset.kind) {
      SyncResetKind.profileRestored => SyncResetPrompt.profileRestored,
      SyncResetKind.householdSourcesRestored =>
        SyncResetPrompt.householdSourcesRestored,
      SyncResetKind.deviceAway => SyncResetPrompt.deviceAway,
    };
    unawaited(_showSyncResetPrompt(prompt, reset.unsyncedChanges));
  }

  /// The profiles asked in this run what to do with their copy of a
  /// household source list that is gone, so reloads do not ask again. The
  /// banner still does, and so does the next start.
  final _askedAboutHouseholdCopy = <String>{};

  /// Asks [profile]'s user what to do with this device's copy of a household
  /// source list that is gone. Closing the question leaves it for later, with
  /// the copy still in use. Returns whether it was answered.
  Future<bool> _askAboutHouseholdCopy(AppProfile profile) async {
    if (!mounted || _resetPromptOpen) return false;
    _resetPromptOpen = true;
    _askedAboutHouseholdCopy.add(profile.id);
    var answered = false;
    try {
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black54,
        builder: (context) => HouseholdSourcesDialog(
          prompt: HouseholdSourcesPrompt.gone,
          loadStatus: () => _householdSources.status(profile),
          onConfirm: (leave) async =>
              answered = await _changeHouseholdSources(profile, false, leave),
        ),
      );
    } finally {
      _resetPromptOpen = false;
    }
    return answered;
  }

  /// Offers the server's copy again for a profile whose copy here was kept
  /// after a reset.
  Future<void> _offerReloadOfKeptProfile() async {
    final profileId = _activeProfileId;
    if (profileId == null) return;
    final counts = await LocalDatabase.instance.getCounts(profileId: profileId);
    await _showSyncResetPrompt(
      SyncResetPrompt.keptOnDevice,
      counts.queuedOperations,
    );
  }

  Future<void> _showSyncResetPrompt(
    SyncResetPrompt prompt,
    int unsyncedChanges,
  ) async {
    if (!mounted || _resetPromptOpen) return;
    _resetPromptOpen = true;
    try {
      await showSyncResetDialog(
        context: context,
        prompt: prompt,
        serverName: _lastSnapshot?.session.serverName ?? '',
        unsyncedChanges: unsyncedChanges,
        onChoose: (choice) => _resolveSyncReset(prompt, choice),
      );
    } finally {
      _resetPromptOpen = false;
    }
  }

  Future<bool> _resolveSyncReset(
    SyncResetPrompt prompt,
    SyncResetChoice choice,
  ) async {
    try {
      switch ((prompt, choice)) {
        case (SyncResetPrompt.householdSourcesRestored, _):
          await _syncOrchestrator.reloadHouseholdSourcesFromServer();
        case (SyncResetPrompt.keptOnDevice, SyncResetChoice.device):
          return true;
        case (_, SyncResetChoice.server):
          await _syncOrchestrator.reloadProfileFromServer();
        case (_, SyncResetChoice.device):
          await _syncOrchestrator.keepDeviceCopy();
      }
    } catch (e) {
      debugPrint('Sync reset failed: $e');
      if (TaskErrorPolicy.isLikelyOfflineError(e)) _markServerUnreachable();
      _showMessage(
        TaskErrorPolicy.isLikelyOfflineError(e)
            ? "Couldn't reach the server. Try again."
            : describeSyncFailure(e),
      );
      return false;
    }
    _refreshSnapshot();
    return true;
  }

  Future<void> _synchronizeNow() async {
    await _opportunisticSyncService.runNow(
      bypassRetryGap: true,
      suppressOfflineErrors: false,
    );
  }

  /// A pull on Watch Now or Library: re-sorts at once, syncs, re-sorts with
  /// what the sync brought, then runs whatever scheduled task is due and
  /// refreshes titles that are out of date. That part is not waited for, since
  /// it can take long and updates the cards in place.
  Future<void> _pullToRefresh() async {
    setState(() => _visit++);
    try {
      await _opportunisticSyncService.runNow(bypassRetryGap: true);
    } on Object catch (error) {
      debugPrint('Pull to refresh sync failed: $error');
      _opportunisticSyncService.reportFailure(error, userAsked: true);
    }
    try {
      await _snapshotFuture;
    } on Object catch (error) {
      // The screen reports it.
      debugPrint('Pull to refresh reload failed: $error');
    }
    if (!mounted) return;
    setState(() => _visit++);
    unawaited(_evaluateScheduledTasks());
  }

  Future<void> _performSyncNow() async {
    if (!await _hasStoredActiveProfile()) {
      return;
    }
    try {
      await _syncOrchestrator.synchronizeNow();
    } catch (error) {
      if (TaskErrorPolicy.isLikelyOfflineError(error)) _markServerUnreachable();
      rethrow;
    }
    // The reload below then finds nothing new to sync for.
    _serverReachable = true;
    if (_homeSnapshotService != null) {
      _refreshSnapshot();
      // A failed reload is reported by the screen.
      unawaited(_snapshotFuture.then(_refreshHouseholdInbox, onError: (_) {}));
    }
  }

  void _requestOpportunisticSync({Duration? initialDebounceDelay}) {
    if (!mounted) return;
    _opportunisticSyncService.requestSync(
      initialDebounceDelay: initialDebounceDelay,
    );
  }

  Future<void> _refreshDiscoveredServers() async {
    if (_discoveringServers) {
      return;
    }

    if (mounted) {
      setState(() {
        _discoveringServers = true;
      });
    } else {
      _discoveringServers = true;
    }

    try {
      final servers = await _serverDiscoveryService.discover();
      if (!mounted) return;
      setState(() {
        _discoveredServers = servers;
      });
    } finally {
      if (mounted) {
        setState(() {
          _discoveringServers = false;
        });
      } else {
        _discoveringServers = false;
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _homeRebuilt.dispose();
    _householdInbox.dispose();
    _pageFilters.dispose();
    _webBuildUpdate.dispose();
    _releaseCheck.dispose();
    _serverConnectionService.protocolMismatch.removeListener(
      _onProtocolMismatchChanged,
    );
    _opportunisticSyncService.dispose();
    _reloadSpinnerTimer?.cancel();
    _serverUrlController.dispose();
    _deviceNameController.dispose();
    _tmdbApiKeyController.dispose();
    _tmdbWatchRegionController.dispose();
    super.dispose();
  }

  Future<HomeSnapshot> _loadSnapshot() async {
    return _homeSnapshotService!.load();
  }

  /// Reloads the screen's data. [offline] skips contacting the server, for
  /// use right after it proved unreachable.
  void _refreshSnapshot({VoidCallback? updateState, bool offline = false}) {
    if (!mounted) {
      return;
    }

    setState(() {
      updateState?.call();
      _snapshotFuture = _reloadSnapshot(
        offline ? _homeSnapshotService!.loadOffline : _loadSnapshot,
      );
    });
  }

  Future<HomeSnapshot> _reloadSnapshot(
    Future<HomeSnapshot> Function() load,
  ) async {
    final generation = ++_reloadGeneration;
    _reloadSpinner.start();
    _reloadSpinnerTimer?.cancel();
    // Rebuild when the spinner is due, in case the screen is waiting on it.
    _reloadSpinnerTimer = Timer(_reloadSpinner.showAfter, () {
      if (mounted && generation == _reloadGeneration) setState(() {});
    });
    try {
      final data = await load();
      _noteServerReachability(data);
      // A profile switched to may be due its own TMDB refresh.
      if (data.session.activeProfileId != _loadedProfileId) {
        _loadedProfileId = data.session.activeProfileId;
        unawaited(_evaluateScheduledTasks());
      }
      _announceProfilesKeptOnDevice(data);
      _announceProfilesGivenAway(data);
      _offerServerSwitch(data.session.serverIdentityChange);
      unawaited(_copyTmdbKeyIfMissing(data));
      if (_activeProfile(data) case final profile?
          when data.householdSourcesAside &&
              !_askedAboutHouseholdCopy.contains(profile.id)) {
        unawaited(_askAboutHouseholdCopy(profile));
      }
      // The inbox follows the reload's online state, so it goes offline and
      // back with the banner.
      final access = _householdInboxAccess(data);
      if (_householdInbox.needsRefresh(
        profileId: data.session.activeProfileId,
        access: access,
      )) {
        unawaited(_refreshHouseholdInbox(data));
      }
      if (generation == _reloadGeneration) {
        final remaining = _reloadSpinner.remainingVisible;
        if (remaining > Duration.zero) {
          await Future<void>.delayed(remaining);
        }
      }
      return data;
    } finally {
      if (generation == _reloadGeneration) _reloadSpinnerTimer?.cancel();
    }
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }

    _toasts.show(message);
  }

  bool _needsProfileSetup(HomeSnapshot data) {
    final activeProfileId = _activeProfileId ?? data.session.activeProfileId;
    if (activeProfileId == null || activeProfileId.isEmpty) {
      return true;
    }

    return data.session.profiles.every(
      (profile) => profile.id != activeProfileId,
    );
  }

  Future<void> _showCreateShowDialog() async {
    final data = await _snapshotFuture;
    if (!mounted) return;

    final request = await showCreateShowDialog(
      context: context,
      searchShows: data.searchForMatchesWhenAddingShows
          ? _tmdbService.searchTitles
          : null,
      fetchBundle: _tmdbService.fetchTitleBundle,
      fetchSeasonEpisodes: _tmdbService.fetchSeasonEpisodes,
      sources: data.sources,
      trackedStatusByTitle: _trackedStatusByTitle(data.shows),
      libraryTitles: [
        for (final show in data.shows)
          (
            title: show.title,
            mediaType: ShowPayloadHelper.extractMediaTypeFromShow(show),
          ),
      ],
      recommendedBy: _recommendedBy(data),
    );

    if (request == null) return;
    // Like the web's Add Show, a service not yet in Sources is added, and
    // there is no message after.
    await _maybeCreateServiceSource(request.service, data.sources);
    await _createLocalShow(
      title: request.title,
      service: request.service,
      status: request.status,
      mediaType: request.mediaType,
      tmdbBundle: request.tmdbBundle,
      payloadUpdates: request.payloadUpdates,
      recommenders: request.recommenders,
    );
  }

  /// Each title's status by its [tmdbTitleKey], for search results.
  static Map<String, String> _trackedStatusByTitle(List<LocalShow> shows) => {
    for (final show in shows)
      ?tmdbTitleKey(
        ShowPayloadHelper.extractMediaTypeFromShow(show),
        ShowPayloadHelper.extractTmdbIdFromShow(show),
      ): ShowPayloadHelper.trackedStatus(
        status: show.status,
        isArchived: show.isArchived,
      ),
  };

  Future<void> _findShowOnTmdb(LocalShow show) async {
    final data = await _snapshotFuture;
    if (!mounted) return;
    final tracked = _trackedStatusByTitle(data.shows);
    final match = await showFindOnTmdbDialog(
      context: context,
      title: show.title,
      mediaType: ShowPayloadHelper.extractMediaTypeFromShow(show),
      search: _tmdbService.searchTitles,
      fetchBundle: _tmdbService.fetchTitleBundle,
      takenLabel: (result) {
        final status = tracked[tmdbTitleKey(result.mediaType, result.tmdbId)];
        return status == null ? null : trackedShowLabel(status);
      },
      show: show,
      sources: data.sources,
    );
    if (match == null) return;
    await _saveMatch(match.bundle, () async {
      await _maybeCreateServiceSource(match.service, data.sources);
      return _showMutationService.matchTitle(
        show,
        match.bundle,
        service: match.service,
      );
    });
  }

  Future<void> _findRecommendationOnTmdb(
    LocalRecommendation recommendation,
  ) async {
    final data = await _snapshotFuture;
    if (!mounted) return;
    final recommended = {
      for (final other in data.recommendations)
        if (ShowPayloadHelper.decodeObjectMap(other.rawJson) case final raw)
          tmdbTitleKey(
            ShowPayloadHelper.mediaTypeOf(raw),
            ShowPayloadHelper.asIntValue(raw['tmdbId']),
          ),
    };
    final match = await showFindOnTmdbDialog(
      context: context,
      title: recommendation.title,
      mediaType: ShowPayloadHelper.mediaTypeOf(
        ShowPayloadHelper.decodeObjectMap(recommendation.rawJson),
      ),
      search: _tmdbService.searchTitles,
      fetchBundle: _tmdbService.fetchTitleBundle,
      takenLabel: (result) =>
          recommended.contains(tmdbTitleKey(result.mediaType, result.tmdbId))
          ? 'Already Recommended'
          : null,
    );
    if (match == null) return;
    await _saveMatch(
      match.bundle,
      () => _recommendationMutationService.matchTitle(
        recommendation,
        match.bundle,
      ),
    );
  }

  /// Saves a title found on TMDB, and offers the undo [save] returns.
  Future<void> _saveMatch(
    TmdbShowBundle bundle,
    Future<Future<void> Function()?> Function() save,
  ) async {
    Future<void> Function()? undo;
    try {
      undo = await save();
    } catch (_) {
      // Said below, as for a title deleted meanwhile.
    }
    _refreshSnapshot();
    _requestOpportunisticSync();
    if (!mounted) return;
    if (undo case final undo?) {
      _toasts.undo(
        'Matched: ${bundle.title}',
        () => unawaited(_undoProgress(undo)),
      );
    } else {
      _showMessage('Failed to save the match.');
    }
  }

  Future<void> _showUpdateProgressDialog(
    LocalShow show, {
    bool atSpecials = false,
  }) async {
    final data = await _snapshotFuture;
    if (!mounted) return;

    final request = await showUpdateProgressDialog(
      context: context,
      show: show,
      atSpecials: atSpecials,
      sources: data.sources,
      fetchSeasonEpisodes: _tmdbService.fetchSeasonEpisodes,
      onFindOnTmdb: () => unawaited(_findShowOnTmdb(show)),
    );

    if (request == null) return;
    await _maybeCreateServiceSource(request.service, data.sources);
    final undo = await _showMutationService.updateProgress(
      show,
      service: request.service,
      status: request.status,
      isArchived: show.isArchived,
      payloadUpdates: request.payloadUpdates,
      marks: request.marks,
    );
    _refreshSnapshot();
    _requestOpportunisticSync();

    if (mounted && undo != null) {
      _toasts.undo(
        'Updated: ${show.title}',
        () => unawaited(_undoProgress(undo)),
      );
    }
  }

  Future<void> _showArchiveShowDialog(LocalShow show) async {
    await _showReviewOrArchiveDialog(show, reviewOnly: false);
  }

  Future<void> _showNotesDialog(LocalShow show) async {
    await _showReviewOrArchiveDialog(show, reviewOnly: true);
  }

  Future<void> _showReviewOrArchiveDialog(
    LocalShow show, {
    required bool reviewOnly,
  }) async {
    final data = _lastSnapshot;
    final recommendedBy = data == null ? null : _recommendedBy(data);
    final request = await showArchiveShowDialog(
      context: context,
      show: show,
      reviewOnly: reviewOnly,
      recommendedBy: recommendedBy,
      recommenders: recommendedBy == null
          ? const []
          : recommenderEntriesOf(recommendedBy, 'show', show.id),
      sources: data?.sources ?? const [],
      onDelete: () => unawaited(_deleteLocalShow(show)),
    );

    if (request == null) return;
    await _updateLocalShow(
      show,
      title: show.title,
      service: request.service,
      status: request.status,
      isArchived: request.isArchived,
      payloadUpdates: request.payloadUpdates,
    );
    if (request.recommenders case final recommenders?) {
      await _afterLocalChange(
        _recommenderRows.setFor(
          profileId: show.profileId,
          parentKind: 'show',
          parentId: show.id,
          entries: recommenders,
        ),
      );
    }
    // No message afterwards: the web's ArchiveModal just closes.
  }

  Future<void> _restoreShow(LocalShow show) async {
    await _updateLocalShow(
      show,
      title: show.title,
      service: show.service,
      // Unarchiving shows interest and not a decision to start.
      status: ShowStatus.wantToWatch,
      isArchived: false,
    );
    // No message afterwards, as on the web.
  }

  Future<void> _maybeCreateServiceSource(
    String? service,
    List<LocalSource> sources,
  ) async {
    final normalizedService = service?.trim();
    if (normalizedService == null ||
        normalizedService.isEmpty ||
        normalizedService.toLowerCase() == 'other' ||
        normalizedService.toLowerCase() == 'unknown') {
      return;
    }

    final exists = sources.any(
      (source) => source.name.toLowerCase() == normalizedService.toLowerCase(),
    );
    if (exists) {
      return;
    }

    await _sourceMutationService.createSource(
      name: normalizedService,
      type: 'streaming',
      networkName: null,
      aliasForSourceId: null,
      providedBySourceId: null,
      suspendedAt: null,
    );
  }

  Future<void> _createLocalShow({
    required String title,
    required String? service,
    required String status,
    required MediaType mediaType,
    TmdbShowBundle? tmdbBundle,
    Map<String, Object?> payloadUpdates = const <String, Object?>{},
    List<RecommenderEntry> recommenders = const [],
  }) async {
    final showId = await _showMutationService.createShow(
      title: title,
      service: service,
      status: status,
      mediaType: mediaType,
      tmdbBundle: tmdbBundle,
      payloadUpdates: payloadUpdates,
    );
    if (recommenders.isNotEmpty) {
      final profileId = await _getStoredActiveProfileId();
      await _recommenderRows.setFor(
        profileId: profileId ?? 'flutter-demo-profile',
        parentKind: 'show',
        parentId: showId,
        entries: recommenders,
      );
    }

    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  Future<LocalShow?> _updateLocalShow(
    LocalShow show, {
    required String title,
    required String? service,
    required String status,
    required bool isArchived,
    Map<String, Object?> payloadUpdates = const <String, Object?>{},
    Duration? syncDebounceDelay,
  }) async {
    final written = await _showMutationService.updateShow(
      show,
      title: title,
      service: service,
      status: status,
      isArchived: isArchived,
      payloadUpdates: payloadUpdates,
    );

    _refreshSnapshot();
    _requestOpportunisticSync(initialDebounceDelay: syncDebounceDelay);
    return written;
  }

  Future<void> _deleteLocalShow(LocalShow show) async {
    await _showMutationService.deleteShow(show);

    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  Future<void> _createLocalSource({
    required String name,
    required String type,
    required String? networkName,
    required String? aliasForSourceId,
    required String? providedBySourceId,
    required int? suspendedAt,
  }) async {
    await _sourceMutationService.createSource(
      name: name,
      type: type,
      networkName: networkName,
      aliasForSourceId: aliasForSourceId,
      providedBySourceId: providedBySourceId,
      suspendedAt: suspendedAt,
    );

    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  Future<void> _updateLocalSource(
    LocalSource source, {
    required String name,
    required String type,
    required String? networkName,
    required String? aliasForSourceId,
    required String? providedBySourceId,
    required int? suspendedAt,
    required bool isActive,
  }) async {
    await _sourceMutationService.updateSource(
      source,
      name: name,
      type: type,
      networkName: networkName,
      aliasForSourceId: aliasForSourceId,
      providedBySourceId: providedBySourceId,
      suspendedAt: suspendedAt,
      isActive: isActive,
    );

    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  /// Opens a web link in the device's browser, saying so if it cannot.
  Future<void> _openLink(Uri url) async {
    var opened = false;
    try {
      opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('Opening $url failed: $e');
    }
    if (!opened) _showMessage('Could not open $url');
  }

  /// Runs after the home screen builds; at most one bump per frame.
  void _signalHomeRebuilt() {
    if (_homeRebuiltPending) return;
    _homeRebuiltPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _homeRebuiltPending = false;
      if (mounted) _homeRebuilt.value++;
    });
  }

  /// Pushes a full-screen page built from the home screen's current state,
  /// rebuilt each time that state changes. The page covers the home
  /// screen's sync banner, so it shows the same banner above itself: a
  /// collision is most often held while the user is still on the page where
  /// they made the change (Sources, say).
  void _pushLivePage(Widget Function(HomeSnapshot data) build) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ValueListenableBuilder<int>(
            valueListenable: _homeRebuilt,
            builder: (context, _, _) {
              final data = _lastSnapshot!;
              final banner = _syncBanner(data);
              // The page keeps its place in the tree whether or not the
              // banner shows, so it keeps its state (a half-typed edit)
              // when the banner comes or goes.
              return Column(
                children: [
                  if (banner == null)
                    const SizedBox.shrink()
                  else
                    Material(
                      type: MaterialType.transparency,
                      child: SafeArea(bottom: false, child: banner),
                    ),
                  Expanded(
                    // The banner takes the status bar's space.
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: banner != null,
                      child: build(data),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  void _openLocalConfiguration() {
    _pushLivePage(
      (data) => LocalConfigurationPage(
        data: data,
        serverUrlController: _serverUrlController,
        deviceNameController: _deviceNameController,
        tmdbApiKeyController: _tmdbApiKeyController,
        tmdbWatchRegionController: _tmdbWatchRegionController,
        discoveredServers: _discoveredServers,
        discoveringServers: _discoveringServers,
        savingConfig: _savingConfig,
        isSyncing: _isSyncing,
        onServerSelected: _connectToDiscoveredServer,
        onRefreshServers: _refreshDiscoveredServers,
        onSaveConfig: _saveConfig,
        onConnectToServer: () =>
            unawaited(_connectToServerFromSetup(switchToHome: false)),
        onClearTmdbApiKey: _clearTmdbApiKey,
        onFetchTmdbKeyFromServer: _fetchTmdbKeyFromServer,
        onManualSync: _performManualSync,
      ),
    );
  }

  void _openManageData() {
    _pushLivePage((data) {
      // No profile only for the moment between Clear Device Data and this
      // page closing.
      final profileId = _activeProfileId ?? data.session.activeProfileId;
      return ManageDataPage(
        exporting: _exporting,
        importing: _importing,
        serverConnected: data.session.instanceId.isNotEmpty,
        deleteAvailability: profileId == null
            ? ProfileResetAvailability.notSyncing
            : _profileResetAvailability(data, profileId),
        isDeletingData: _isDeletingData,
        isResettingDevice: _isResettingDevice,
        savingConfig: _savingConfig,
        onExport: (choice, anchor) => unawaited(_exportData(choice, anchor)),
        onImport: (anchor) => unawaited(_importData(anchor)),
        onDeleteProfileData: () => unawaited(_deleteProfileData()),
        onResetDeviceData: () => unawaited(_resetDeviceData()),
      );
    });
  }

  /// Manage Data's Export. Backups of this profile are built on the device
  /// from its own data, so they work offline and for a profile the server
  /// has never seen; Full Server Backup is the server's own file.
  Future<void> _exportData(ExportChoice choice, BuildContext anchor) async {
    final data = _lastSnapshot;
    if (_exporting || data == null) return;
    final session = data.session;
    final profileId = _activeProfileId ?? session.activeProfileId;
    final profile = _sessionProfileService.activeProfileFor(session, profileId);
    if (profileId == null || profile == null) return;

    setState(() => _exporting = true);
    try {
      final now = DateTime.now();
      final mdnsName = session.instanceId.isEmpty ? null : session.mdnsName;
      const pretty = JsonEncoder.withIndent('  ');
      final (String fileName, String contents) = switch (choice) {
        ExportChoice.profile || ExportChoice.showsOnly => (
          backupFileName(
            mdnsName: mdnsName,
            scope: profile.name,
            showsOnly: choice == ExportChoice.showsOnly,
            now: now,
          ),
          pretty.convert(
            await buildDeviceBackup(
              choice == ExportChoice.profile
                  ? DeviceBackupKind.profile
                  : DeviceBackupKind.showsOnly,
              DeviceBackupInput(
                session: session,
                profile: profile,
                shows: await LocalDatabase.instance.getShows(
                  profileId: profileId,
                ),
                // The list the profile uses, and its own as well while
                // that is the household's.
                sources: await LocalDatabase.instance.getSources(
                  profileId: profile.sourceScopeId,
                ),
                ownSources: profile.useHouseholdSources
                    ? await LocalDatabase.instance.getSources(
                        profileId: profileId,
                      )
                    : null,
                recommendations: await LocalDatabase.instance
                    .getRecommendations(profileId: profileId),
                contacts: await LocalDatabase.instance.getContacts(
                  profileId: profileId,
                ),
                recommenders: await LocalDatabase.instance.getRecommenders(
                  profileId: profileId,
                ),
                episodeMarks: await LocalDatabase.instance.getEpisodeMarks(
                  profileId: profileId,
                ),
                schemaVersion: LocalDatabase.schemaVersion,
                exportedAt: now.millisecondsSinceEpoch,
              ),
            ),
          ),
        ),
        ExportChoice.full => (
          backupFileName(
            mdnsName: mdnsName,
            scope: 'full',
            showsOnly: false,
            now: now,
          ),
          await _withSyncClient((client) => client.getFullBackup()),
        ),
        ExportChoice.recommendations => (
          recommendationsFileName(now),
          pretty.convert(
            await _recommendationsCode(
              profileId: profileId,
              senderName: profile.name,
              shows: data.shows,
            ),
          ),
        ),
      };
      if (!anchor.mounted) return;
      final delivery = await shareOrSaveFile(
        fileName: fileName,
        contents: contents,
        mimeType: 'application/json',
        anchor: anchor,
      );
      if (delivery case FileSaved(:final path)) {
        _showMessage('Saved to $path');
      }
    } on ShareSheetError catch (e) {
      _showMessage(e.message);
    } catch (e) {
      debugPrint('Export failed: $e');
      _showMessage('Failed to export data: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// Manage Data's Import, as the web's: a friend invite opens the Friend
  /// Network, and a profile backup is merged into this profile on the device
  /// and queued for sync like any edit.
  Future<void> _importData(BuildContext anchor) async {
    final data = _lastSnapshot;
    if (_importing || data == null) return;
    final profileId = _activeProfileId ?? data.session.activeProfileId;
    if (profileId == null) return;

    final ImportFile file;
    try {
      final picked = await openFile();
      if (picked == null) return;
      file = await readImportFile(await picked.readAsString());
    } catch (e) {
      debugPrint('Import failed: $e');
      _showMessage('Failed to read file: $e');
      return;
    }
    switch (file) {
      case RefusedImportFile(:final message):
        _showMessage(message);
      case FriendInviteImportFile(:final name, profileId: final friendId):
        await _showFriendNetworkSheet(
          data.session,
          FriendDraft(name: name, friendProfileId: friendId),
        );
      case BackupImportFile(:final backup, :final showCount):
        if (!anchor.mounted) return;
        final strategy = await showImportStrategyDialog(
          context: anchor,
          showCount: showCount,
          replace: _profileResetAvailability(data, profileId),
        );
        if (strategy == null || !mounted) return;
        setState(() => _importing = true);
        try {
          final summary = switch (strategy) {
            ReplaceImportStrategy()
                when data.session.deviceOnlyProfileIds.contains(profileId) =>
              _importSummary(await _replaceProfileOnDevice(profileId, backup)),
            ReplaceImportStrategy() =>
              await _syncOrchestrator.replaceProfileOnServer(backup)
                  ? 'Import complete.'
                  : 'Nothing was imported. Answer the sync question first, '
                        'then try again.',
            MergeImportStrategy() => _importSummary(
              await mergeBackupIntoProfile(
                database: LocalDatabase.instance,
                profileId: profileId,
                backup: backup,
              ),
            ),
            RecommendationsImportStrategy(:final recommenderName) =>
              _recommendationImportSummary(
                await importBackupAsRecommendations(
                  database: LocalDatabase.instance,
                  profileId: profileId,
                  backup: backup,
                  recommenderName: recommenderName,
                ),
              ),
          };
          _refreshSnapshot();
          _requestOpportunisticSync();
          _showMessage(summary);
        } catch (e) {
          debugPrint('Import failed: $e');
          if (TaskErrorPolicy.isLikelyOfflineError(e)) _markServerUnreachable();
          _showMessage('Failed to import file: $e');
        } finally {
          if (mounted) setState(() => _importing = false);
        }
    }
  }

  /// Manage Data's Delete All My Data, whose tap-twice button is the
  /// confirmation. Like Replace, it runs on the server for a profile on
  /// one and on this device for a profile only here.
  Future<void> _deleteProfileData() async {
    final data = _lastSnapshot;
    if (_isDeletingData || data == null) return;
    final profileId = _activeProfileId ?? data.session.activeProfileId;
    if (profileId == null) return;
    setState(() => _isDeletingData = true);
    try {
      final String message;
      if (data.session.deviceOnlyProfileIds.contains(profileId)) {
        await deleteProfileDataOnDevice(
          database: LocalDatabase.instance,
          profileId: profileId,
        );
        message = 'All your data was deleted.';
      } else {
        message = await _syncOrchestrator.deleteProfileDataOnServer()
            ? 'All your data was deleted.'
            : 'Nothing was deleted. Answer the sync question first, then '
                  'try again.';
      }
      _refreshSnapshot();
      _showMessage(message);
    } catch (e) {
      debugPrint('Delete data failed: $e');
      if (TaskErrorPolicy.isLikelyOfflineError(e)) _markServerUnreachable();
      _showMessage('Failed to delete data: $e');
    } finally {
      if (mounted) setState(() => _isDeletingData = false);
    }
  }

  /// Replace and Delete All My Data run on the server for a profile on one,
  /// so its other devices learn of it, and on this device for a profile
  /// only here.
  ProfileResetAvailability _profileResetAvailability(
    HomeSnapshot data,
    String profileId,
  ) {
    if (data.session.deviceOnlyProfileIds.contains(profileId)) {
      return ProfileResetAvailability.onDevice;
    }
    if (data.keptOnDevice) return ProfileResetAvailability.notSyncing;
    return data.session.instanceId.isEmpty
        ? ProfileResetAvailability.needsConnection
        : ProfileResetAvailability.onServer;
  }

  static String _importSummary(BackupMergeResult result) {
    String count(int n, String one, String many) => '$n ${n == 1 ? one : many}';
    final parts = [
      if (result.showsAdded > 0)
        '${count(result.showsAdded, 'show', 'shows')} added',
      if (result.showsUpdated > 0)
        '${count(result.showsUpdated, 'show', 'shows')} updated',
      if (result.sourcesAdded > 0)
        '${count(result.sourcesAdded, 'source', 'sources')} added',
      if (result.recommendationsAdded > 0)
        '${count(result.recommendationsAdded, 'recommendation', 'recommendations')} added',
      if (result.friendsAdded > 0)
        '${count(result.friendsAdded, 'friend', 'friends')} added',
    ];
    return parts.isEmpty
        ? 'Import complete. Nothing in the backup was new.'
        : 'Import complete: ${parts.join(', ')}.';
  }

  static String _recommendationImportSummary(
    RecommendationImportResult result,
  ) {
    String count(int n) =>
        '$n ${n == 1 ? 'recommendation' : 'recommendations'}';
    final parts = [
      if (result.added > 0) '${count(result.added)} added',
      if (result.updated > 0) '${count(result.updated)} updated',
    ];
    return parts.isEmpty
        ? 'Import complete. Nothing in the backup was new.'
        : 'Import complete: ${parts.join(', ')}.';
  }

  /// Every show as one share code's JSON for friends, as the web's Export
  /// as Recommendations saves it.
  Future<Map<String, Object?>> _recommendationsCode({
    required String profileId,
    required String senderName,
    required List<LocalShow> shows,
  }) {
    final name = senderName.trim();
    return buildShareCode(
      senderId: profileId,
      bundle: ShareBundle(
        senderName: name.isEmpty ? 'A Friend' : name,
        shows: [for (final show in shows) ShareBundleShow.fromLocalShow(show)],
        timestamp: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// Opened from Library's Manage Sources button and from Settings.
  void _openSourcesPage() {
    _pushLivePage(
      (data) => SourcesPage(
        sources: data.sources,
        onAddService: (name, type) => unawaited(_addSource(name, type)),
        onActivate: (source) => unawaited(_setSourceActive(source, true)),
        onSuspend: (source) => unawaited(_setSourceActive(source, false)),
        onDelete: (source) => unawaited(_deleteSource(source)),
        onSaveEdit: _saveSourceEdit,
        onAddCustom: (name, type, networkName) =>
            unawaited(_addSource(name, type, networkName: networkName)),
        onNotice: _showMessage,
      ),
    );
  }

  /// From a major service's tile or the Add Custom Source form on the
  /// Sources page. No message on success, as on the web.
  Future<void> _addSource(
    String name,
    String type, {
    String? networkName,
  }) async {
    try {
      await _createLocalSource(
        name: name,
        type: type,
        networkName: networkName,
        aliasForSourceId: null,
        providedBySourceId: null,
        suspendedAt: null,
      );
    } catch (e) {
      debugPrint('Adding source $name failed: $e');
      _showMessage('Failed to add source. Try again.');
    }
  }

  /// Suspending records when, which the Library's suspended groups and the
  /// new-episode checks read; turning a source back on clears it. No message,
  /// as on the web.
  Future<void> _setSourceActive(LocalSource source, bool active) async {
    try {
      await _updateLocalSource(
        source,
        name: source.name,
        type: source.type,
        networkName: source.networkName,
        aliasForSourceId: source.aliasForSourceId,
        providedBySourceId: source.providedBySourceId,
        suspendedAt: active ? null : DateTime.now().millisecondsSinceEpoch,
        isActive: active,
      );
    } catch (e) {
      debugPrint('Updating source ${source.name} failed: $e');
      _showMessage('Unable to update source status. Try again.');
      return;
    }
  }

  /// The Sources page's Edit sheet, which does not change availability.
  /// Returns whether it saved; on failure the sheet stays open, as on the
  /// web.
  Future<bool> _saveSourceEdit(LocalSource source, SourceEdit edit) async {
    try {
      await _updateLocalSource(
        source,
        name: edit.name,
        type: edit.type,
        networkName: edit.networkName,
        aliasForSourceId: edit.aliasForSourceId,
        providedBySourceId: edit.providedBySourceId,
        suspendedAt: source.suspendedAt,
        isActive: source.isActive,
      );
      return true;
    } catch (e) {
      debugPrint('Saving source ${source.name} failed: $e');
      _showMessage('Unable to save source changes. Try again.');
      return false;
    }
  }

  /// The tile's tap-twice trash is the confirmation; no message afterwards,
  /// as on the web.
  Future<void> _deleteSource(LocalSource source) async {
    await _sourceMutationService.deleteSource(source);
    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  /// Saves from the Recs add form. Like the web there is no message on
  /// success. Returns whether it was saved.
  Future<bool> _saveRecommendation(RecommendationDraft draft) async {
    try {
      await _recommendationMutationService.createRecommendation(
        title: draft.title,
        recommenders: draft.recommenders,
        service: draft.service,
        notes: draft.notes,
        mediaType: draft.mediaType,
        tmdbId: draft.tmdbId,
        posterUrl: draft.posterUrl,
      );
    } catch (e) {
      _showMessage('Failed to add recommendation.');
      return false;
    }
    _refreshSnapshot();
    _requestOpportunisticSync();
    return true;
  }

  /// Show suggestions for the Recs add form. With no TMDB key there are
  /// none, and the title is typed by hand.
  Future<List<TmdbSearchResult>> _searchShowsIfConfigured(String query) async {
    if (!await _tmdbService.isConfigured()) return const [];
    return _tmdbService.searchTitles(query);
  }

  /// The card's tap-twice button is the confirmation, and like the web there
  /// is no message afterwards.
  Future<void> _deleteRecommendation(LocalRecommendation recommendation) async {
    await _recommendationMutationService.deleteRecommendation(recommendation);

    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  /// Accepts like the web: the show is created, the page stays on Recs, and
  /// an undo toast can put the recommendation back. Returns whether it was
  /// accepted.
  ///
  /// The show's service is the one source it is on, the user's pick when it
  /// is on several, and none when it is on none or is a movie
  /// (`SourceHelper.recommendationServices`). Dismissing the pick accepts
  /// nothing.
  Future<bool> _acceptRecommendation(LocalRecommendation recommendation) async {
    final HomeSnapshot data;
    try {
      data = await _snapshotFuture;
    } catch (_) {
      _showMessage('Failed to accept recommendation.');
      return false;
    }
    final options = SourceHelper.recommendationServices(
      mediaType: ShowPayloadHelper.mediaTypeOf(
        ShowPayloadHelper.decodeObjectMap(recommendation.rawJson),
      ),
      service: recommendation.service,
      tmdbData: recommendation.tmdbData,
      sources: data.sources,
    );
    String? service = options.firstOrNull;
    if (options.length > 1) {
      if (!mounted) return false;
      service = await showServiceChoiceDialog(
        context,
        title: recommendation.title,
        options: options,
        labelFor: (name) => sourceLabel(name, data.sources),
      );
      if (service == null) return false;
    }

    final ({LocalShow show, LocalRecommendation accepted})? result;
    final List<RecommenderEntry> recommenders;
    try {
      // Kept for Undo, which puts them back on the restored recommendation.
      recommenders = await _recommendationMutationService.recommendersOf(
        profileId: recommendation.profileId,
        parentKind: 'recommendation',
        parentId: recommendation.id,
      );
      final tmdbBundle = await _fetchTmdbBundleForAccept(recommendation);
      result = await _recommendationMutationService.acceptRecommendation(
        recommendation,
        service: service,
        tmdbBundle: tmdbBundle,
      );
    } catch (e) {
      _showMessage('Failed to accept recommendation.');
      return false;
    } finally {
      _refreshSnapshot();
      _requestOpportunisticSync();
    }

    // Gone since the list drew it: deleted, or accepted on another device.
    if (result == null) {
      _showMessage('Failed to accept recommendation.');
      return false;
    }
    final (:show, :accepted) = result;
    if (mounted) {
      _toasts.undo(
        'Accepted: ${accepted.title}',
        () =>
            unawaited(_undoAcceptRecommendation(accepted, show, recommenders)),
      );
    }
    return true;
  }

  Future<TmdbShowBundle?> _fetchTmdbBundleForAccept(
    LocalRecommendation recommendation,
  ) async {
    final raw = ShowPayloadHelper.decodeObjectMap(recommendation.rawJson);
    final tmdbId = ShowPayloadHelper.asIntValue(raw['tmdbId']);
    if (tmdbId == null || !await _tmdbService.isConfigured()) {
      return null;
    }
    try {
      return await _tmdbService
          .fetchTitleBundle(
            ShowPayloadHelper.mediaTypeOf(raw),
            tmdbId,
            stored: ShowPayloadHelper.extractTmdbData(raw),
          )
          .timeout(_acceptTmdbWait);
    } catch (_) {
      return null;
    }
  }

  Future<void> _undoAcceptRecommendation(
    LocalRecommendation recommendation,
    LocalShow show,
    List<RecommenderEntry> recommenders,
  ) async {
    try {
      await _showMutationService.deleteShow(show);
      await _recommendationMutationService.restoreRecommendation(
        recommendation,
        recommenders: recommenders,
      );
    } catch (e) {
      _showMessage(
        'Could not undo. Recommendation may need to be re-added manually.',
      );
    } finally {
      _refreshSnapshot();
      _requestOpportunisticSync();
    }
  }

  /// Imports a friend's code on the device, then refreshes and syncs.
  /// Returns how many recommendations were added.
  Future<int> _importShareCode(ShareImportPreview preview) async {
    final count = await _shareImportService.import(preview);
    _refreshSnapshot();
    _requestOpportunisticSync();
    return count;
  }

  Future<void> _showFriendNetworkSheet(
    SessionBootstrapResult session, [
    FriendDraft? draft,
  ]) {
    final profileId = _activeProfileId ?? session.activeProfileId;
    final profileName = session.profiles
        .where((profile) => profile.id == profileId)
        .map((profile) => profile.name.trim())
        .firstOrNull;

    return showFriendNetworkSheet(
      context: context,
      profileId: profileId,
      // The web's invite falls back to the same name.
      profileName: profileName == null || profileName.isEmpty
          ? 'A Friend'
          : profileName,
      loadData: () async {
        if (profileId == null) {
          return (
            contacts: const <LocalContact>[],
            recommenders: const <LocalRecommender>[],
            titleOf: (LocalRecommender _) => null,
          );
        }
        final database = LocalDatabase.instance;
        return (
          contacts: await database.getContacts(profileId: profileId),
          recommenders: await database.getRecommenders(profileId: profileId),
          titleOf: _parentTitles(
            await database.getShows(profileId: profileId),
            await database.getRecommendations(profileId: profileId),
          ),
        );
      },
      onAddFriend: (draft) async {
        final contact = await _contactMutationService.createContact(
          name: draft.name,
          friendProfileId: draft.friendProfileId,
        );
        _refreshSnapshot();
        _requestOpportunisticSync();
        return contact;
      },
      onLinkRecommenders: (rows, contactId) =>
          _afterLocalChange(_recommenderRows.relink(rows, contactId)),
      onRenameFriend: (contact, name) => _afterLocalChange(
        _contactMutationService.updateContact(
          contact,
          name: name,
          friendProfileId: contact.friendProfileId,
        ),
      ),
      onDeleteFriend: (contact) =>
          _afterLocalChange(_contactMutationService.deleteContact(contact)),
      checkShareCode: _shareImportService.check,
      importShareCode: _importShareCode,
      initialDraft: draft,
    );
  }

  /// Titles of shows and recommendations, for naming a recommender row's
  /// parent.
  String? Function(LocalRecommender row) _parentTitles(
    List<LocalShow> shows,
    List<LocalRecommendation> recommendations,
  ) {
    final titles = {
      for (final show in shows) 'show:${show.id}': show.title,
      for (final rec in recommendations) 'recommendation:${rec.id}': rec.title,
    };
    return (row) => titles['${row.parentKind}:${row.parentId}'];
  }

  /// What the "Recommended by" field needs, from the snapshot on screen.
  RecommendedByContext _recommendedBy(HomeSnapshot data) =>
      RecommendedByContext(
        contacts: [...data.contacts]..sort((a, b) => a.name.compareTo(b.name)),
        recommenders: data.recommenders,
        titleOf: _parentTitles(data.shows, data.recommendations),
        addFriend: (name) async {
          final contact = await _contactMutationService.createContact(
            name: name,
            friendProfileId: null,
          );
          _requestOpportunisticSync();
          return contact;
        },
        linkRows: (rows, contactId) =>
            _afterLocalChange(_recommenderRows.relink(rows, contactId)),
      );

  /// Waits for a local write, then refreshes the screen and queues a sync.
  Future<void> _afterLocalChange(Future<void> change) async {
    await change;
    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  Future<void> _saveConfig() async {
    final rawUrl = _serverUrlController.text.trim();
    final deviceName = _deviceNameController.text.trim();
    final tmdbApiKey = _tmdbApiKeyController.text.trim();
    final tmdbWatchRegion = _tmdbWatchRegionController.text
        .trim()
        .toUpperCase();
    // The setup screen asks for a name before anything else, so one is never
    // taken away here either.
    if (deviceName.isEmpty) {
      _showMessage('Enter a name for this device.');
      return;
    }

    setState(() {
      _savingConfig = true;
    });

    try {
      await _deviceSettingsService.saveDeviceSettings(
        serverBaseUrl: rawUrl,
        useMdnsDiscovery: _useMdnsDiscovery,
        deviceName: deviceName,
        tmdbApiKey: tmdbApiKey,
        tmdbWatchRegion: tmdbWatchRegion,
      );
      _refreshSnapshot();
      // Saving lasts until the page has the stored values, so Save
      // Settings does not light up between the write and the reload.
      await _snapshotFuture.then((_) {}, onError: (_) {});
      _showMessage('Device settings saved locally.');
    } finally {
      if (mounted) {
        setState(() {
          _savingConfig = false;
        });
      }
    }
  }

  Future<void> _connectToServerFromSetup({
    String? transientBaseUrl,
    bool allowServerIdentityChange = false,
    bool switchToHome = true,
  }) async {
    final rawUrl = _serverUrlController.text.trim();
    setState(() {
      _savingConfig = true;
    });

    try {
      await _saveDeviceName();
      final currentConfig = await _serverConnectionService.stableConfig();
      await _serverConnectionService.saveStableConfig(
        currentConfig.copyWith(serverBaseUrl: rawUrl),
      );
      final session = await _bootstrapService!.connectToConfiguredServer(
        transientBaseUrl: transientBaseUrl,
        allowServerIdentityChange: allowServerIdentityChange,
      );
      setState(() {
        if (switchToHome) {
          _selectedTabIndex = 0;
        }
        _activeProfileId = session.activeProfileId;
        _hasHydratedUiFromSnapshot = false;
        _snapshotFuture = _reloadSnapshot(
          () => _homeSnapshotService!.load(sessionOverride: session),
        );
      });
      if (session.profiles.isEmpty) {
        _showMessage(
          'Connected to ${session.serverName}, but no profiles are available yet.',
        );
      }
    } on ServerIdentityMismatchException catch (error) {
      if (!mounted) return;
      var switched = false;
      await _askToSwitchServer(
        ServerIdentityChange(
          instanceId: error.actualInstanceId,
          serverName: error.serverName,
        ),
        switchTo: () async {
          switched = true;
          await _connectToServerFromSetup(
            transientBaseUrl: transientBaseUrl,
            allowServerIdentityChange: true,
            switchToHome: switchToHome,
          );
          return true;
        },
      );
      // Kept the previous server: the new address stays saved but is not
      // connected, so stop showing the previous server as connected.
      if (!switched) _refreshSnapshot(offline: true);
    } on Object catch (error) {
      if (mounted) {
        _showMessage(
          '${_serverConnectErrorMessage(error, rawUrl)} The address is saved.',
        );
        // The address stays saved (an address entered away from home works
        // once back), but the page must stop showing the previous server as
        // connected. Offline, so rediscovery cannot swap the address back.
        _refreshSnapshot(offline: true);
      }
    } finally {
      if (mounted) {
        setState(() {
          _savingConfig = false;
        });
      }
    }
  }

  Future<void> _connectToDiscoveredServer(DiscoveredServer server) async {
    _serverUrlController.text = server.baseUrl;
    await _connectToServerFromSetup(
      transientBaseUrl: server.resolvedBaseUrl,
      allowServerIdentityChange: true,
      switchToHome: _selectedTabIndex != 3,
    );
  }

  /// Names the address tried, so a mistyped one is easy to spot.
  String _serverConnectErrorMessage(Object error, String address) {
    final tried = address.isEmpty
        ? ClientAppConfig.defaults.serverBaseUrl
        : address;
    // A server that answered but not as MyTV expects (a wrong port, say):
    // the reason helps. A timeout or network error says nothing more useful.
    if (error is ProtocolMismatchException) {
      return 'Could not connect to $tried. ${error.message}';
    }
    if (error is SessionBootstrapException) {
      return 'Could not connect to $tried: ${error.message}.';
    }
    debugPrint('Connecting to $tried failed: $error');
    return 'Could not reach $tried.';
  }

  TmdbKeyProvisioningService _tmdbKeyProvisioningService() {
    return TmdbKeyProvisioningService(
      secureSettings: _secureSettingsService,
      serverConnectionService: _serverConnectionService,
    );
  }

  bool _copyingTmdbKey = false;

  /// Copies the server's TMDB key when a load reached a server that shares
  /// one and the device has none. Every load looks, not only connecting to a
  /// server, because the web build is connected from the start. It waits for
  /// a profile, so a browser tab used only to install the app takes no key.
  Future<void> _copyTmdbKeyIfMissing(HomeSnapshot data) async {
    if (_copyingTmdbKey ||
        !data.session.canProvideTmdbKey ||
        data.tmdbApiKey.isNotEmpty ||
        _needsProfileSetup(data)) {
      return;
    }
    _copyingTmdbKey = true;
    try {
      final result = await _tmdbKeyProvisioningService().provisionIfEmpty();
      if (result != TmdbKeyProvisioningResult.stored) return;
      final key = await _secureSettingsService.readTmdbApiKey();
      if (!mounted) return;
      // A key being typed in Local Configuration stays.
      if (_tmdbApiKeyController.text.trim().isEmpty) {
        _tmdbApiKeyController.text = key ?? '';
      }
      _refreshSnapshot();
      _showMessage('TMDB API key copied from server.');
    } finally {
      _copyingTmdbKey = false;
    }
  }

  Future<void> _fetchTmdbKeyFromServer() async {
    final hasExistingKey = _tmdbApiKeyController.text.trim().isNotEmpty;
    if (hasExistingKey) {
      final shouldReplace = await showDialog<bool>(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: const Text('Replace TMDB API Key?'),
            content: const Text(
              'This will replace the TMDB API key stored on this device with the key provided by the connected server.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Replace'),
              ),
            ],
          );
        },
      );
      if (shouldReplace != true) {
        return;
      }
    }

    setState(() {
      _savingConfig = true;
    });

    try {
      final result = await _tmdbKeyProvisioningService().fetchAndStore();
      if (result == TmdbKeyProvisioningResult.stored) {
        final key = await _secureSettingsService.readTmdbApiKey();
        _tmdbApiKeyController.text = key ?? '';
        _refreshSnapshot();
        // As in _saveConfig: the key is stored, so Save Settings stays off.
        await _snapshotFuture.then((_) {}, onError: (_) {});
        _showMessage('TMDB API key copied from server.');
      } else if (result == TmdbKeyProvisioningResult.unavailable) {
        _showMessage('This server is not providing a TMDB API key.');
      } else {
        _showMessage('Could not fetch the TMDB API key from the server.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _savingConfig = false;
        });
      }
    }
  }

  Future<void> _clearTmdbApiKey() async {
    final confirmed = await confirmClearTmdbApiKeyDialog(context: context);

    if (!confirmed) {
      return;
    }

    await _deviceSettingsService.clearTmdbApiKey();

    // The field empties once the page has the stored (empty) key, so Save
    // Settings does not light up in between.
    _refreshSnapshot();
    await _snapshotFuture.then((_) {}, onError: (_) {});
    if (!mounted) return;
    _tmdbApiKeyController.clear();
    _showMessage('TMDB API key removed from this device.');
  }

  /// From Manage Data's Danger Zone, whose tap-twice button is the
  /// confirmation, as the web's Delete All My Data.
  Future<void> _resetDeviceData() async {
    setState(() {
      _isResettingDevice = true;
    });

    try {
      await _deviceSettingsService.resetDeviceData();
      // The web build also deletes the emptied database from the browser's
      // storage and starts again by reloading (reloadAfterClearingDevice).
      if (kIsWeb) {
        await LocalDatabase.instance.deleteFromDevice();
        await reloadAfterClearingDevice();
        return;
      }

      _bootstrapService = SessionBootstrapService(
        database: LocalDatabase.instance,
        discoveryService: _serverDiscoveryService,
        serverConnectionService: _serverConnectionService,
      );

      _serverUrlController.clear();
      _deviceNameController.clear();
      _tmdbApiKeyController.clear();
      _tmdbWatchRegionController.clear();
      _activeProfileId = null;
      _useMdnsDiscovery = ClientAppConfig.defaults.useMdnsDiscovery;
      _selectedTabIndex = 0;
      _libraryState = LibraryState.wantToWatch;
      _pageFilters.forgetAll();
      _releaseCheck.forget();
      _hasHydratedUiFromSnapshot = false;
      _discoveredServers = const [];

      _refreshSnapshot();
      unawaited(_refreshDiscoveredServers());
      // The pages over the home screen belong to the profile just cleared.
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
      _showMessage('Device data reset complete.');
    } finally {
      if (mounted) {
        setState(() {
          _isResettingDevice = false;
        });
      }
    }
  }

  Future<void> _onActiveProfileChanged(String? profileId) async {
    if (profileId == null || profileId == _activeProfileId) return;
    await _activateProfile(profileId);
  }

  Future<void> _selectProfileFromSetup(String profileId) async {
    await _saveDeviceName();
    await _onActiveProfileChanged(profileId);
  }

  Future<void> _activateProfile(String profileId) async {
    if (await _syncOrchestrator.needsJoin(profileId)) {
      await _joinProfile(profileId);
      return;
    }
    await _sessionProfileService.setActiveProfileId(profileId);
    if (mounted) {
      setState(() {
        _activeProfileId = profileId;
        _isSyncing = true;
      });
    }

    var unreachable = false;
    try {
      await _opportunisticSyncService.runExclusive(
        _syncOrchestrator.bootstrapActiveProfileFromServer,
      );
    } on Object catch (error) {
      // An unreachable server is normal for the installed app: the profile
      // is switched and shows its data from this device, and the next sync
      // catches up, so only the screen goes offline, as for any other sync.
      unreachable = TaskErrorPolicy.isLikelyOfflineError(error);
      if (mounted && !unreachable) {
        final session = _lastSnapshot?.session;
        final name = session == null
            ? 'this profile'
            : _sessionProfileService
                      .activeProfileFor(session, profileId)
                      ?.name ??
                  'this profile';
        final reason = error is SyncClientException ? error.message : '$error';
        _showMessage(
          "Couldn't sync $name with ${session?.serverName ?? 'the server'}: "
          '$reason',
        );
      }
    } finally {
      if (mounted) {
        _refreshSnapshot(
          updateState: () {
            _activeProfileId = profileId;
            _isSyncing = false;
          },
          offline: unreachable,
        );
      }
    }
  }

  /// Joins a server profile this device has never held. It becomes the
  /// active profile only once its data is stored here; if joining fails,
  /// nothing changes and the user can try again.
  Future<void> _joinProfile(String profileId) async {
    if (mounted) {
      setState(() {
        _isSyncing = true;
      });
    }
    var joined = false;
    var unreachable = false;
    try {
      await _opportunisticSyncService.runExclusive(() async {
        await _syncOrchestrator.joinProfile(profileId);
        await _sessionProfileService.setActiveProfileId(profileId);
      });
      joined = true;
    } on Object catch (error) {
      unreachable = TaskErrorPolicy.isLikelyOfflineError(error);
      if (mounted) {
        _showMessage(
          unreachable
              ? "Server unavailable, could not load profile. "
                    "Try again when server is available."
              : "Couldn't load this profile: $error",
        );
      }
    } finally {
      if (mounted) {
        _refreshSnapshot(
          updateState: () {
            if (joined) _activeProfileId = profileId;
            _isSyncing = false;
          },
          offline: unreachable,
        );
      }
    }
  }

  /// What the profile editor's sync choice offers for [profile], or for
  /// a new profile when it is null.
  ProfileSyncSetting _profileSyncSetting(
    SessionBootstrapResult session,
    AppProfile? profile, {
    String? deviceId,
    String deviceName = '',
  }) {
    final serverName = _serverLabel(session);
    if (profile != null && !session.deviceOnlyProfileIds.contains(profile.id)) {
      final ownerName = profile.ownerDeviceName?.trim() ?? '';
      return OnServerSync(
        serverName: serverName,
        connected: session.instanceId.isNotEmpty,
        owner: profileOwner(
          profile,
          deviceId: deviceId,
          deviceName: deviceName,
        ),
        ownerDeviceName: ownerName.isEmpty ? null : ownerName,
      );
    }
    final hasServer =
        _lastSnapshot?.config.serverBaseUrl.trim().isNotEmpty ?? false;
    if (!hasServer) return const NoServerSync();
    return ChoosableSync(
      serverName: serverName,
      private: profile?.private ?? false,
      connected: session.instanceId.isNotEmpty,
    );
  }

  /// The server's name for messages. Offline the session has none, so this
  /// says what it is.
  String _serverLabel(SessionBootstrapResult session) =>
      session.instanceId.isNotEmpty ? session.serverName : 'the server';

  Future<void> _showAddProfileDialog(SessionBootstrapResult session) async {
    if (!mounted) return;
    await showProfileEditorDialog(
      context: context,
      sync: _profileSyncSetting(session, null),
      onSave: (edit) async {
        await _saveDeviceName();
        final AppProfile profile;
        final bool serverUnreachable;
        try {
          (:profile, :serverUnreachable) = await _sessionProfileService
              .createProfile(
                session,
                name: edit.name,
                initials: edit.initials,
                color: edit.color,
                private: edit.private,
              );
        } on Object catch (error) {
          return 'Could not create the profile: $error';
        }

        _refreshSnapshot(
          updateState: () {
            _activeProfileId = profile.id;
          },
          offline: serverUnreachable,
        );
        final serverName = _serverLabel(session);
        final waiting =
            !edit.private && (serverUnreachable || session.instanceId.isEmpty);
        _showMessage(
          edit.private
              ? '${profile.name} was created on this device.'
              : waiting
              ? '${profile.name} was created on this device and joins '
                    '$serverName the next time this device reaches it.'
              : '${profile.name} was created on ${session.serverName}.',
        );
        if (waiting) _requestOpportunisticSync();
        return null;
      },
    );
  }

  /// The editor for an existing profile. A profile only on this device is
  /// saved here, and with Sync with server chosen it waits to join the
  /// server; a profile on the server is saved here too and its change
  /// synced.
  Future<void> _showEditProfileDialog(
    SessionBootstrapResult session,
    AppProfile profile,
  ) async {
    final deviceOnly = session.deviceOnlyProfileIds.contains(profile.id);
    final deviceId = await _deviceIdFuture;
    final deviceName = await DeviceIdentityService(
      database: LocalDatabase.instance,
    ).getDeviceName();
    if (!mounted) return;
    AppProfile? join;
    var synced = false;
    String? tookLocal;
    final outcome = await showProfileEditorDialog(
      context: context,
      profile: profile,
      sync: _profileSyncSetting(
        session,
        profile,
        deviceId: deviceId,
        deviceName: deviceName,
      ),
      removeLabel: deviceOnly ? 'Delete Profile' : 'Remove from This Device',
      onSave: (edit) async {
        if (deviceOnly) {
          final saved = await _sessionProfileService.updateLocalProfile(
            profile,
            name: edit.name,
            initials: edit.initials,
            color: edit.color,
            private: edit.private,
          );
          if (saved == null) {
            return '${profile.name} is no longer on this device.';
          }
          if (!edit.private) join = saved;
          return null;
        }
        await _sessionProfileService.saveServerProfileEdit(
          profile,
          name: edit.name,
          initials: edit.initials,
          color: edit.color,
        );
        synced = true;
        if (!edit.private) return null;
        // Confirmed in the editor. The sync it starts with also sends the
        // edit just saved.
        try {
          await _opportunisticSyncService.runExclusive(
            () => _syncOrchestrator.takeProfileLocal(profile.id),
          );
        } on Object catch (error) {
          debugPrint('Taking ${profile.id} local failed: $error');
          return TaskErrorPolicy.isLikelyOfflineError(error)
              ? "Couldn't reach ${_serverLabel(session)}, so ${edit.name} "
                    'is still on it.'
              : "Couldn't make ${edit.name} local: ${describeSyncFailure(error)}";
        }
        tookLocal = edit.name;
        return null;
      },
    );
    if (!mounted || outcome == null) return;
    if (tookLocal case final name?) {
      _refreshSnapshot();
      _showMessage('$name is now local to this device.');
      return;
    }
    if (outcome == ProfileEditorOutcome.removeRequested) {
      await _removeProfile(session, profile);
      return;
    }
    // A profile already waiting, edited offline, joins on a later sync as
    // before; trying now would only end in "couldn't reach".
    if (join case final joining?
        when profile.private || session.instanceId.isNotEmpty) {
      await _joinServerNow(session, joining);
      return;
    }
    _refreshSnapshot();
    // Sent with the profile's next sync, like any edit; an edit to another
    // profile waits until that profile is next used here. A private
    // profile's name and picture reach the server with the next sync too,
    // which registers it again.
    if (synced || (deviceOnly && profile.private)) _requestOpportunisticSync();
  }

  Future<void> _saveDeviceName() async {
    await SessionBootstrapService.saveDeviceName(
      LocalDatabase.instance,
      _deviceNameController.text,
    );
  }

  Future<void> _showProfileChooser(SessionBootstrapResult session) async {
    final action = await showProfileChooserDialog(
      context: context,
      profiles: session.profiles,
      activeProfileId: _activeProfileId ?? session.activeProfileId,
      deviceOnlyProfileIds: session.deviceOnlyProfileIds,
      waitingToJoinProfileIds: session.waitingToJoinProfileIds,
    );
    if (action == null) return;

    switch (action.type) {
      case ProfileChooserActionType.select:
        final profile = action.profile;
        if (profile == null) return;
        await _onActiveProfileChanged(profile.id);
        break;
      case ProfileChooserActionType.add:
        await _showAddProfileChoice(session);
        break;
      case ProfileChooserActionType.edit:
        final profile = action.profile;
        if (profile == null) return;
        await _showEditProfileDialog(session, profile);
        break;
    }
  }

  /// Runs the sync that joins [profile], saved with Sync with server
  /// chosen, so the user hears at once whether it got there. The join and its messages
  /// are [SyncOrchestrator.joinWaitingProfiles]'s; this adds the message
  /// for a server that cannot be reached, then makes the profile active
  /// once it has joined and syncs it.
  Future<void> _joinServerNow(
    SessionBootstrapResult session,
    AppProfile profile,
  ) async {
    if (_isSyncing) {
      // The sync under way may have started before the save; one after it
      // makes sure.
      _requestOpportunisticSync();
      return;
    }
    // Its answer decides what the profile joins with, so it comes first; the
    // profile waits for it.
    if (profile.householdSourcesAside != null &&
        !await _askAboutHouseholdCopy(profile)) {
      _refreshSnapshot();
      return;
    }
    if (!mounted) return;
    setState(() {
      _isSyncing = true;
    });
    try {
      await _synchronizeNow();
    } on Object catch (error) {
      debugPrint('Sync after joining failed: $error');
      _showMessage(
        TaskErrorPolicy.isLikelyOfflineError(error)
            ? "Couldn't reach ${_serverLabel(session)}, so ${profile.name} "
                  "joins it when it's back."
            : describeSyncFailure(error),
      );
    }
    final joined = !await SessionBootstrapService.isDeviceOnlyProfile(
      LocalDatabase.instance,
      profile.id,
    );
    if (!mounted) return;
    if (joined && _activeProfileId != profile.id) {
      await _sessionProfileService.setActiveProfileId(profile.id);
      _activeProfileId = profile.id;
      _requestOpportunisticSync();
    }
    _refreshSnapshot(
      updateState: () {
        _isSyncing = false;
      },
    );
  }

  /// Add Profile from the chooser: create a profile, or add one of the
  /// server's that this device does not hold yet. Without a server there is
  /// nothing to add, so it goes straight to creating one.
  Future<void> _showAddProfileChoice(SessionBootstrapResult session) async {
    final hasServer =
        _lastSnapshot?.config.serverBaseUrl.trim().isNotEmpty ?? false;
    if (!hasServer) {
      await _showAddProfileDialog(session);
      return;
    }
    final onDevice = {for (final profile in session.profiles) profile.id};
    final choice = await showServerProfileAddDialog(
      context: context,
      profiles: [
        for (final profile in session.serverProfiles)
          if (!onDevice.contains(profile.id)) profile,
      ],
      serverName: _serverLabel(session),
      connected: session.instanceId.isNotEmpty,
    );
    if (choice == null || !mounted) return;
    switch (choice.type) {
      case ProfileAddChoiceType.createNew:
        await _showAddProfileDialog(session);
      case ProfileAddChoiceType.connectExisting:
        final profile = choice.profile;
        // Choosing it loads it from the server and makes it active, which
        // adds it to this device.
        if (profile != null) await _onActiveProfileChanged(profile.id);
    }
  }

  /// Takes [profile] off this device after a confirm. A profile only on
  /// this device is deleted. A server profile's unsent changes are sent
  /// first if the server can be reached, and dropped if not; the profile
  /// stays on the server. So are a private profile's changes to the household
  /// source list, which others share. Removing the active profile goes back to
  /// choosing one, which is first run when no profile is left.
  Future<void> _removeProfile(
    SessionBootstrapResult session,
    AppProfile profile,
  ) async {
    final deviceOnly = session.deviceOnlyProfileIds.contains(profile.id);
    final unsent = deviceOnly
        ? 0
        : await LocalDatabase.instance.countQueuedOperations(
            profileId: profile.id,
          );
    if (!mounted) return;
    final confirmed = await confirmRemoveProfileDialog(
      context: context,
      profileName: profile.name,
      serverName: deviceOnly ? null : _serverLabel(session),
      unsentChanges: unsent,
    );
    if (!confirmed || !mounted) return;

    // No sync may land between sending and deleting, or one of this
    // profile would write its rows back after they were deleted.
    if (!deviceOnly && unsent > 0) setState(() => _isSyncing = true);
    final sent = await _opportunisticSyncService.runExclusive(() async {
      final sent =
          (!deviceOnly && unsent == 0) ||
          await _syncOrchestrator.sendBeforeRemoving(profile.id);
      await _sessionProfileService.removeProfileFromDevice(profile);
      return sent;
    });
    if (mounted && !deviceOnly && unsent > 0) {
      setState(() => _isSyncing = false);
    }
    if (deviceOnly && profile.private) {
      unawaited(_syncOrchestrator.unregisterPrivateProfile(profile.id));
    }
    if (!mounted) return;
    final wasActive =
        (_activeProfileId ?? session.activeProfileId) == profile.id;
    _refreshSnapshot(
      updateState: () {
        if (wasActive) _activeProfileId = null;
      },
    );
    _showMessage(
      deviceOnly
          ? '${profile.name} was deleted.'
          : sent
          ? '${profile.name} was removed from this device.'
          : "${profile.name} was removed from this device. Changes that "
                "couldn't be sent were lost.",
    );
  }

  Future<void> _performManualSync() async {
    if (_isSyncing) return;
    setState(() {
      _isSyncing = true;
    });
    try {
      final activeProfileId = _activeProfileId;
      // A profile waiting to join syncs, which joins it, and a private one
      // using the household source list syncs that.
      if (activeProfileId != null &&
          await SessionBootstrapService.sourceScopeId(
                LocalDatabase.instance,
                activeProfileId,
              ) !=
              householdSourceScopeId &&
          await SessionBootstrapService.isDeviceOnlyProfile(
            LocalDatabase.instance,
            activeProfileId,
          ) &&
          !(await SessionBootstrapService.waitingToJoinProfiles(
            LocalDatabase.instance,
          )).any((profile) => profile.id == activeProfileId)) {
        _showMessage(
          "This profile is device-only, so it isn't on the server. To change "
          'this, edit the profile and choose Sync with server.',
        );
        return;
      }
      if (_lastSnapshot?.keptOnDevice ?? false) {
        await _offerReloadOfKeptProfile();
        return;
      }
      await _synchronizeNow();
      _refreshSnapshot();
      _showMessage('Sync completed successfully.');
    } catch (e) {
      debugPrint('Sync failed: $e');
      _showMessage(
        TaskErrorPolicy.isLikelyOfflineError(e)
            ? withCertificateHint("Couldn't reach the server.")
            : describeSyncFailure(e),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSyncing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<HomeSnapshot>(
      future: _snapshotFuture,
      initialData: _lastSnapshot,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Startup initialization failed: ${snapshot.error}'),
            ),
          );
        }

        final data = snapshot.data!;
        _lastSnapshot = data;
        _checkServerHttps(data.config.serverBaseUrl);
        _signalHomeRebuilt();
        // While a reload runs, the builder still has the previous snapshot,
        // whose settings may be out of date (a just-changed server address).
        if (snapshot.connectionState == ConnectionState.done) {
          _scheduleUiHydration(data);
        }
        var needsSetup = _needsProfileSetup(data);
        if (snapshot.connectionState == ConnectionState.waiting &&
            needsSetup != _showingProfileSetup) {
          // This data is from before the reload, so it may not have the
          // profile just created or chosen. Keep the screen that is up
          // rather than switch on it; if the reload is slow, show the
          // spinner (see ReloadSpinnerTiming).
          if (_reloadSpinner.spinnerDue) {
            _reloadSpinner.markShown();
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          needsSetup = _showingProfileSetup;
        }
        _showingProfileSetup = needsSetup;
        if (_installChecklistDue(data)) {
          // Blank for the moment the server takes to say whether there is a
          // certificate to install.
          if (_httpsAnsweredFor != data.config.serverBaseUrl) {
            return const Scaffold();
          }
          return Scaffold(
            body: SafeArea(
              child: InstallChecklist(
                certificate: _serverCertificate,
                onOpenCertificatePanel: () =>
                    _openCertificatePanel(forInstall: false),
                onUseInBrowser: () => unawaited(_useBrowserTab()),
              ),
            ),
          );
        }
        if (needsSetup) {
          return Scaffold(
            appBar: AppBar(title: const Text("Who's watching?")),
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: ProfileSetupContent(
                session: data.session,
                serverUrlController: _serverUrlController,
                deviceNameController: _deviceNameController,
                discoveredServers: _discoveredServers,
                discoveringServers: _discoveringServers,
                savingConfig: _savingConfig,
                onProfileSelected: (profileId) {
                  unawaited(_selectProfileFromSetup(profileId));
                },
                onCreateProfile: () => _showAddProfileDialog(data.session),
                onAddProfile: () => _showAddProfileChoice(data.session),
                onServerSelected: _connectToDiscoveredServer,
                onRefreshServers: _refreshDiscoveredServers,
                onConnectToServer: _connectToServerFromSetup,
                onOpenCertificatePanel: _certificateLinkOnFirstScreen
                    ? () => _openCertificatePanel(forInstall: true)
                    : null,
              ),
            ),
          );
        }

        Widget body;
        switch (_selectedTabIndex) {
          case 0:
            body = _buildWatchNowTab(data);
            break;
          case 1:
            body = _buildLibraryTab(data);
            break;
          case 2:
            body = _buildRecsTab(data);
            break;
          case 3:
            body = _buildSettingsTab(data);
            break;
          default:
            body = _buildWatchNowTab(data);
        }

        // Every tab draws its own in-page header (profile, title, actions),
        // as on the web, so the app bar holds only the sync banner.
        final banner = _syncBanner(data);
        return Scaffold(
          appBar: PreferredSize(
            preferredSize: Size.fromHeight(
              banner == null ? 0 : SyncBanner.height,
            ),
            child: SafeArea(
              bottom: false,
              child: banner ?? const SizedBox.shrink(),
            ),
          ),
          body: body,
          bottomNavigationBar: NavigationBar(
            selectedIndex: _selectedTabIndex,
            onDestinationSelected: (index) {
              setState(() {
                _selectedTabIndex = index;
                // Opening Settings asks the server about its HTTPS again, as
                // the web's Settings does, so an answer missed at launch
                // (the server was unreachable) does not hide its entries
                // until the next resume.
                if (index == _settingsTabIndex) _httpsAskedOf = null;
                // Share mode belongs to the Library page, as on the web.
                _libraryShareSelection = null;
                _search = (profileId: null, text: '');
              });
              // Offline, a tab switch tries the server again (within the
              // sync service's retry gap), so the app reconnects soon after
              // the server is back without waiting for an edit.
              if (data.config.serverBaseUrl.trim().isNotEmpty &&
                  (data.session.instanceId.isEmpty ||
                      _opportunisticSyncService.waitingOutRetryGap)) {
                _requestOpportunisticSync();
              }
              if (index == _recsTabIndex) {
                // As on the web, opening Recs clears its dot even if the
                // sends waiting there are left alone.
                unawaited(_householdInbox.markSeen());
                unawaited(_refreshHouseholdInbox(data));
              }
            },
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: 'Home',
              ),
              const NavigationDestination(
                icon: Icon(Icons.video_library_outlined),
                selectedIcon: Icon(Icons.video_library),
                label: 'Library',
              ),
              NavigationDestination(
                // The web's red dot for household sends that arrived since
                // Recs was last opened.
                icon: Badge(
                  isLabelVisible: _householdInbox.unseenCount > 0,
                  backgroundColor: MyTvPalette.of(context).badge,
                  child: const Icon(Icons.tips_and_updates_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible: _householdInbox.unseenCount > 0,
                  backgroundColor: MyTvPalette.of(context).badge,
                  child: const Icon(Icons.tips_and_updates),
                ),
                label: 'Recs',
              ),
              const NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: 'Settings',
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildWatchNowTab(HomeSnapshot data) {
    final pageFilter = _pageFilterFor(data, FilterPage.watchNow);
    return WatchNowTabContent(
      shows: filterShows(
        data.shows,
        data.recommenders,
        pageFilter.filter,
        FilterPage.watchNow,
      ),
      libraryShows: data.shows,
      viewKey: pageFilter.viewKey,
      listKey: pageFilter.listKey,
      filterButton: pageFilter.button,
      onClearFilter: pageFilter.onClear,
      sources: data.sources,
      posterUrlForPath: _tmdbService.posterUrlForPath,
      onAddShow: _showCreateShowDialog,
      onRefresh: _pullToRefresh,
      controls: _listControls(
        data,
        _watchNowView.sortList ?? SortList.watchNow,
      ),
      onStartWatchingNewRelease: _startWatchingNewRelease,
      onDismissNewRelease: _dismissNewRelease,
      onMarkShowWatched: _markShowWatched,
      onWatchLater: _toggleWatchLater,
      onCaughtUp: (show) =>
          unawaited(_setShowStatus(show, ShowStatus.caughtUp)),
      onUpdateProgress: _showUpdateProgressDialog,
      onOpenSpecials: (show) =>
          _showUpdateProgressDialog(show, atSpecials: true),
      onEditNotes: _showNotesDialog,
      onArchive: _showArchiveShowDialog,
      onThereIsMore: _startWatchingNewRelease,
      onAddMovieSource: _addStreamingSource,
      view: _watchNowView,
      onViewChanged: _setWatchNowView,
      profileButton: _buildProfileChooser(data),
    );
  }

  /// Remembered on this device, as the web remembers it in the browser.
  static const _watchNowViewKey = 'watchNow.view';
  static const _libraryStateKey = 'library.state';

  ListSort _sortOf(SortList list) => _listSorts[list] ?? list.choices.first;

  /// [list]'s search and sort. The search belongs to the page and profile it
  /// was typed on; each list's sort is remembered on this device, as the web
  /// remembers it in the browser.
  ListControls _listControls(HomeSnapshot data, SortList list) {
    final profileId = _activeProfileId ?? data.session.activeProfileId;
    return ListControls(
      search: _search.profileId == profileId ? _search.text : '',
      onSearch: (text) =>
          setState(() => _search = (profileId: profileId, text: text)),
      sort: _sortOf(list),
      onSort: (sort) {
        setState(() => _listSorts[list] = sort);
        unawaited(
          LocalDatabase.instance.setSetting(
            key: _listSortKey(list),
            value: sort.name,
          ),
        );
      },
    );
  }

  static String _listSortKey(SortList list) => 'listSort.${list.name}';

  Future<void> _loadListSorts() async {
    for (final list in SortList.values) {
      String? stored;
      try {
        stored = await LocalDatabase.instance.getSetting(_listSortKey(list));
      } catch (_) {
        // Unreadable reads as the usual order; the next change writes it.
      }
      if (!mounted) return;
      setState(() => _listSorts[list] ??= list.parse(stored));
    }
  }

  Future<void> _loadWatchNowView() async {
    String? stored;
    try {
      stored = await LocalDatabase.instance.getSetting(_watchNowViewKey);
    } catch (_) {
      // Unreadable reads as Available; the next change writes it again.
    }
    if (!mounted) return;
    setState(() => _watchNowView = WatchNowView.parse(stored));
  }

  void _setWatchNowView(WatchNowView view) {
    setState(() => _watchNowView = view);
    unawaited(
      LocalDatabase.instance.setSetting(
        key: _watchNowViewKey,
        value: view.name,
      ),
    );
  }

  Future<void> _loadLibraryState() async {
    String? stored;
    try {
      stored = await LocalDatabase.instance.getSetting(_libraryStateKey);
    } catch (_) {
      // Unreadable reads as Want to Watch; the next change writes it again.
    }
    if (!mounted) return;
    setState(() => _libraryState = LibraryState.parse(stored));
  }

  void _setLibraryState(LibraryState state) {
    setState(() => _libraryState = state);
    unawaited(
      LocalDatabase.instance.setSetting(
        key: _libraryStateKey,
        value: state.name,
      ),
    );
  }

  /// The page header's profile circle, which opens the profile chooser.
  /// A green dot marks a connected server, and where it sits says whether
  /// this profile syncs with it: at the bottom when only the device is
  /// connected (the profile is only on this device, or this device kept
  /// its own copy after a reset), at the top when the profile syncs too.
  /// Position rather than a second color carries the difference, so it
  /// reads without telling colors apart. Being offline is normal for the
  /// installed app, so it shows nothing.
  Widget _buildProfileChooser(HomeSnapshot data) {
    final session = data.session;
    final profile =
        _sessionProfileService.activeProfileFor(
          session,
          _activeProfileId ?? session.activeProfileId,
        ) ??
        const AppProfile(id: '', name: 'Profile');
    final connected = session.instanceId.isNotEmpty;
    final profileSyncs = connected && _unsyncedReason(data) == null;
    final palette = MyTvPalette.of(context);

    return Tooltip(
      message: profileSyncs
          ? 'Switch profile (syncing with ${session.serverName})'
          : connected
          ? "Switch profile (connected to ${session.serverName}; this "
                "profile isn't syncing)"
          : 'Switch profile',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => _showProfileChooser(session),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ProfileAvatar(profile: profile, size: 32),
            if (connected)
              Positioned(
                right: -1,
                top: profileSyncs ? -1 : null,
                bottom: profileSyncs ? null : -1,
                child: Container(
                  key: ValueKey(
                    profileSyncs
                        ? 'profile-syncing-dot'
                        : 'server-connected-dot',
                  ),
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: palette.online,
                    shape: BoxShape.circle,
                    border: Border.all(color: palette.surface, width: 2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String? _activeProfileName(SessionBootstrapResult session) {
    return _sessionProfileService
        .activeProfileFor(session, _activeProfileId ?? session.activeProfileId)
        ?.name;
  }

  Future<void> _startWatchingNewRelease(LocalShow show) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _updateLocalShow(
      show,
      title: show.title,
      service: show.service,
      status: 'watching',
      isArchived: false,
      payloadUpdates: {'lastWatchedAt': now},
    );
  }

  Future<LocalShow?> _setShowStatus(LocalShow show, String status) =>
      _updateLocalShow(
        show,
        title: show.title,
        service: show.service,
        status: status,
        isArchived: show.isArchived,
      );

  /// Off Watch Now without archiving, keeping the position. The card stays
  /// for the visit, where the same button takes it back.
  Future<void> _toggleWatchLater(LocalShow show) async {
    if (show.status == ShowStatus.wantToWatch) {
      await _setShowStatus(show, ShowStatus.watching);
      return;
    }
    final written = await _setShowStatus(show, ShowStatus.wantToWatch);
    if (!mounted || written == null) return;
    _toasts.undo(
      'Watch later: ${show.title}',
      () => unawaited(_setShowStatus(written, show.status)),
    );
  }

  Future<void> _dismissNewRelease(LocalShow show) async {
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final latest = ShowPayloadHelper.newestEpisode(raw);
    if (latest == null) return;

    await _updateLocalShow(
      show,
      title: show.title,
      service: show.service,
      status: show.status,
      isArchived: show.isArchived,
      payloadUpdates: {
        'lastAcknowledgedEpisode': 'S${latest.season}E${latest.episode}',
      },
    );
  }

  Future<void> _markShowWatched(LocalShow show) async {
    final undo = await _showMutationService.markWatched(
      show,
      watchedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _refreshSnapshot();
    _requestOpportunisticSync(initialDebounceDelay: _watchedSyncDebounceDelay);

    if (!mounted || undo == null) return;
    _toasts.undo(
      'Marked watched: ${show.title}',
      () => unawaited(_undoProgress(undo)),
    );
  }

  Future<void> _undoProgress(ProgressUndo undo) async {
    await undo();
    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  Widget _buildLibraryTab(HomeSnapshot data) {
    final state = _libraryState;
    final controls = _listControls(data, state.sortList);
    // A search is read by the filter as All is, so that Type can narrow the
    // movies it finds whichever state is open ([FilterPage]).
    final page = controls.searching ? FilterPage.library : state.filterPage;
    final pageFilter = _pageFilterFor(data, page);
    final listed = filterShows(
      data.shows,
      data.recommenders,
      pageFilter.filter,
      page,
    );
    final buckets = LibraryOrdering.buckets(listed, data.sources);
    // Whether Suspended is offered reads the whole library, so it does not
    // vanish while the filter hides its shows.
    final hasSuspendedShows = LibraryOrdering.buckets(
      data.shows,
      data.sources,
    ).suspended.isNotEmpty;
    List<LocalShow> titlesIn(LibraryState state) => switch (state) {
      LibraryState.all => listed,
      LibraryState.wantToWatch => buckets.wantToWatch,
      LibraryState.watching => buckets.watching,
      LibraryState.suspended => buckets.suspended,
      LibraryState.archive => buckets.archive,
    };
    return LibraryTabContent(
      hasSuspendedShows: hasSuspendedShows,
      filterButton: pageFilter.button,
      onClearFilter: pageFilter.onClear,
      state: state,
      onStateChanged: _setLibraryState,
      visibleShows: titlesIn(state),
      controls: controls,
      searchable: [
        for (final other in LibraryState.values)
          if (other != LibraryState.all)
            (key: other.label, shows: titlesIn(other)),
      ],
      onRefresh: _pullToRefresh,
      libraryShows: data.shows,
      viewKey: pageFilter.viewKey,
      listKey: pageFilter.listKey,
      sources: data.sources,
      posterUrlForPath: _tmdbService.posterUrlForPath,
      onAddShow: _showCreateShowDialog,
      onUpdateProgress: _showUpdateProgressDialog,
      onOpenSpecials: (show) =>
          _showUpdateProgressDialog(show, atSpecials: true),
      onArchiveShow: _showArchiveShowDialog,
      onEditNotes: _showNotesDialog,
      onFindOnTmdb: _findShowOnTmdb,
      onRestoreShow: _restoreShow,
      onStartWatching: _startWatchingNewRelease,
      onWatchLater: _toggleWatchLater,
      onAddMovieSource: _addStreamingSource,
      onShareShow: _toggleShareSelection,
      shareSelection: _libraryShareSelection,
      onCancelShare: () => setState(() => _libraryShareSelection = null),
      onShareSelected: _shareSelectedShows,
      // The card's delete rail is the confirmation, and the web shows no
      // message afterwards.
      onDeleteShow: _deleteLocalShow,
      onManageSources: _openSourcesPage,
      profileButton: _buildProfileChooser(data),
    );
  }

  void _toggleShareSelection(LocalShow show) {
    setState(() {
      final selection = _libraryShareSelection;
      if (selection == null) {
        _libraryShareSelection = {show.id};
        return;
      }
      final next = {...selection};
      if (!next.remove(show.id)) next.add(show.id);
      // Deselecting the last show leaves share mode, as on the web.
      _libraryShareSelection = next.isEmpty ? null : next;
    });
  }

  Future<void> _shareSelectedShows() async {
    final selection = _libraryShareSelection;
    if (selection == null || selection.isEmpty) return;
    final data = await _snapshotFuture;
    if (!mounted) return;

    final shows = data.shows
        .where((show) => selection.contains(show.id))
        .toList();
    // Back returns to share mode with the picks kept, to add more; picks
    // emptied in the sheet end it.
    final kept = await _openShareSheet(
      data,
      shows: shows,
      selected: selection,
      canGoBack: true,
    );
    if (!mounted) return;
    setState(
      () => _libraryShareSelection = kept == null || kept.isEmpty ? null : kept,
    );
  }

  /// The Recs header's Share, like the web's: every library show is listed
  /// and none is picked yet.
  Future<void> _shareFromRecs() async {
    final data = await _snapshotFuture;
    if (!mounted) return;
    await _openShareSheet(data, shows: data.shows, selected: const {});
  }

  /// Who the Share sheet's Household tab can send to in [data], or why it
  /// cannot. The server lists the recipients, because private profiles
  /// registered from other devices are not in this device's profile list.
  Future<HouseholdShareState> _householdShareState(HomeSnapshot data) async {
    final session = data.session;
    final hasServer = data.config.serverBaseUrl.trim().isNotEmpty;
    final offlineMessage = SharedMessages.needsServer(
      'share with household profiles',
    );
    final String? message = !hasServer
        ? 'Connect to a server to share with household profiles.'
        : session.instanceId.isEmpty
        ? offlineMessage
        : session.waitingToJoinProfileIds.contains(session.activeProfileId)
        ? "This profile hasn't joined ${session.serverName} yet. You can "
              'share with household profiles once it has.'
        : data.keptOnDevice
        ? "This profile isn't syncing with ${session.serverName} on this "
              'device. Reload it from the server to share with household '
              'profiles.'
        : null;
    if (message != null) {
      return (
        recipients: const <ShareRecipient>[],
        unavailableMessage: message,
        canRetry: hasServer && session.instanceId.isEmpty,
      );
    }
    try {
      final rows = await _withSyncClient(
        (client) => client.fetchHouseholdRecipients(),
      );
      final recipients = [
        for (final row in rows)
          if (row['id'] case final String id when id.isNotEmpty)
            ShareRecipient(
              id: id,
              label: _profileShareLabel(
                row['name'] as String? ?? '',
                row['ownerDeviceName'] as String?,
              ),
            ),
      ]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
      return (
        recipients: recipients,
        unavailableMessage: null,
        canRetry: false,
      );
    } catch (error) {
      if (!TaskErrorPolicy.isLikelyOfflineError(error)) {
        return (
          recipients: const <ShareRecipient>[],
          unavailableMessage: "Couldn't load the household's profiles: $error",
          canRetry: true,
        );
      }
      _markServerUnreachable();
      return (
        recipients: const <ShareRecipient>[],
        unavailableMessage: offlineMessage,
        canRetry: true,
      );
    }
  }

  /// Tries the server (a sync, which reloads the screen either way) and
  /// gives the Household tab's state after it.
  Future<HouseholdShareState> _recheckHouseholdShare() async {
    try {
      await _opportunisticSyncService.runNow(bypassRetryGap: true);
    } on Object catch (error) {
      debugPrint('Household recheck sync failed: $error');
    }
    return _householdShareState(await _snapshotFuture);
  }

  /// Whether the active profile is private: on this device alone, with
  /// its data never sent, though registered with the server by identity so
  /// household sends reach it.
  Future<bool> _activeProfileIsPrivate() async {
    final profileId = await _getStoredActiveProfileId();
    if (profileId == null) return false;
    final private = await SessionBootstrapService.privateProfiles(
      LocalDatabase.instance,
    );
    return private.any((profile) => profile.id == profileId);
  }

  /// Opens the Share sheet listing [shows], with [selected] ticked. With
  /// [canGoBack], returns the shows still picked when the user went Back;
  /// see [showShareSheet].
  Future<Set<String>?> _openShareSheet(
    HomeSnapshot data, {
    required List<LocalShow> shows,
    required Set<String> selected,
    bool canGoBack = false,
  }) async {
    final session = data.session;
    final profileId = session.activeProfileId;
    final sent = profileId == null
        ? const <LocalSentRecommendation>[]
        : await LocalDatabase.instance.getSentRecommendations(
            profileId: profileId,
          );
    final household = await _householdShareState(data);
    if (!mounted) return null;
    return showShareSheet(
      context: context,
      shows: shows,
      selectedShowIds: selected,
      sources: data.sources,
      posterUrlForPath: _tmdbService.posterUrlForPath,
      household: household,
      recheckHousehold: _recheckHouseholdShare,
      onCreateCode: (shows) => _createShareCode(session: session, shows: shows),
      onSendHousehold: (shows, recipientIds) => _sendHouseholdShare(
        shows,
        recipientIds,
        labels: {
          for (final recipient in household.recipients)
            recipient.id: recipient.label,
        },
      ),
      checkHousehold: _checkHouseholdShare,
      // A friend without a profile id cannot be matched to a later send.
      friends: [
        for (final contact in data.contacts)
          if (contact.friendProfileId case final friendProfileId?
              when friendProfileId.isNotEmpty)
            ShareFriend(profileId: friendProfileId, name: contact.name),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
      sent: [
        for (final row in sent)
          (
            friendProfileId: row.friendProfileId,
            mediaType: row.mediaType,
            tmdbId: row.tmdbId,
            title: row.title,
          ),
      ],
      onRecordSent: profileId == null
          ? null
          : (shows, friends) async {
              await SentRecordService(
                database: LocalDatabase.instance,
              ).recordSent(
                profileId: profileId,
                shows: [
                  for (final show in shows)
                    ShowPayloadHelper.titleKeyOfShow(show),
                ],
                friendProfileIds: [
                  for (final friend in friends) friend.profileId,
                ],
              );
              _requestOpportunisticSync();
            },
      canGoBack: canGoBack,
    );
  }

  /// Which of [shows] each household recipient already has, for the Share
  /// sheet's marks. The server answers from its own copy, so a show not
  /// synced yet gets no mark; the send syncs first and filters either way.
  Future<Map<String, List<String>>> _checkHouseholdShare(
    List<LocalShow> shows,
    List<String> recipientIds,
  ) async {
    final client = await _buildSyncClient();
    return client.checkHouseholdRecipients(
      shows: _offeredShows(shows),
      recipientProfileIds: recipientIds,
    );
  }

  /// [shows] as a household send carries them, by this device's show id.
  static Map<String, ShareBundleShow> _offeredShows(List<LocalShow> shows) => {
    for (final show in shows) show.id: ShareBundleShow.fromLocalShow(show),
  };

  /// Builds the share code on this device, so sharing with friends works
  /// without a server.
  Future<ShareCode> _createShareCode({
    required SessionBootstrapResult session,
    required List<LocalShow> shows,
  }) async {
    final profileId = session.activeProfileId;
    if (profileId == null) {
      throw const ShareSheetError('Choose a profile before sharing.');
    }
    final senderName = session.profiles
        .where((profile) => profile.id == profileId)
        .map((profile) => profile.name.trim())
        .firstOrNull;
    final bundle = ShareBundle(
      senderName: senderName == null || senderName.isEmpty
          ? 'A Friend'
          : senderName,
      shows: [for (final show in shows) ShareBundleShow.fromLocalShow(show)],
      timestamp: DateTime.now().millisecondsSinceEpoch,
    );
    final code = await buildShareCode(senderId: profileId, bundle: bundle);
    return (message: shareMessage(code), bundle: bundle);
  }

  /// Sends [shows] to household profiles. [labels] names each recipient
  /// for the result message. Throws a [ShareSheetError] when every
  /// recipient already had every show, so the sheet stays open saying so.
  Future<void> _sendHouseholdShare(
    List<LocalShow> shows,
    List<String> recipientIds, {
    required Map<String, String> labels,
  }) async {
    final HouseholdSendResult result;
    try {
      // The send carries the shows, so nothing needs syncing first. A
      // private sender must be registered, which a sync normally does.
      if (await _activeProfileIsPrivate()) {
        await _syncOrchestrator.registerPrivateProfiles();
      }
      final client = await _buildSyncClient();
      result = await client.sendLocalRecommendations(
        shows: _offeredShows(shows),
        recipientProfileIds: recipientIds,
      );
    } catch (error) {
      if (!TaskErrorPolicy.isLikelyOfflineError(error)) rethrow;
      // Now known to be offline: show it in the banner, and say so in the
      // sheet, which stays open with the picks kept.
      _markServerUnreachable();
      throw const ShareSheetError(
        "Can't reach the MyTV server. Share again when you're connected.",
      );
    }
    String label(String id) => labels[id] ?? 'Someone';
    final message = householdSendMessage([
      for (final recipient in result.sent) label(recipient.profileId),
    ], result.skipped.map(label).toList());
    // Nothing went anywhere, so the sheet stays open to pick again.
    if (result.sent.isEmpty) throw ShareSheetError(message);
    _showMessage(message);
  }

  static const _recsTabIndex = 2;
  static const _settingsTabIndex = 3;

  void _onHouseholdInboxChanged() {
    if (mounted) setState(() {});
  }

  void _onPageFiltersChanged() {
    if (mounted) setState(() {});
  }

  /// The page filter as [page] uses it: the profile's filter, the header
  /// button that opens its sheet, and Clear while it is on there.
  /// `viewKey` changes with the profile, what the filter keeps or a pull to
  /// refresh.
  /// `listKey` is the part of it the user chose.
  ({
    PageFilter filter,
    Widget button,
    VoidCallback? onClear,
    String viewKey,
    String listKey,
  })
  _pageFilterFor(HomeSnapshot data, FilterPage page) {
    final profileId = _activeProfileId ?? data.session.activeProfileId;
    final filter = profileId == null
        ? PageFilter.empty
        : _pageFilters.filterFor(profileId);
    void save(PageFilter next) {
      if (profileId != null) _pageFilters.set(profileId, next);
    }

    final effective = effectivePageFilter(filter, page, data.recommenders);
    final isOn = effective.isOn;
    return (
      filter: filter,
      button: PageFilterButton(
        isOn: isOn,
        onPressed: () => showPageFilterSheet(
          context: context,
          page: page,
          filter: filter,
          recommenders: data.recommenders,
          onChanged: save,
        ),
      ),
      onClear: isOn ? () => save(filter.clearedOn(page)) : null,
      viewKey: '$_visit|$profileId|${effective.encode()}',
      listKey: '$profileId|${filter.encode()}',
    );
  }

  void _onWebBuildUpdateChanged() {
    if (mounted) setState(() {});
  }

  void _onReleaseCheckChanged() {
    if (mounted) setState(() {});
  }

  void _onProtocolMismatchChanged() {
    if (mounted) setState(() {});
  }

  /// The server speaks another API protocol, so nothing syncs and changes
  /// wait on the device. The web build reloads into the server's build; a
  /// native build has to be updated, and an older server too.
  Widget? _protocolMismatchBanner() {
    switch (_serverConnectionService.protocolMismatch.value) {
      case null:
        return null;
      case ProtocolMismatch.clientOlder when kIsWeb:
        return SyncBanner(
          message: 'MyTV was updated · Tap to reload',
          onTap: () => unawaited(_reloadToNewBuild(evenIfCurrent: true)),
        );
      case ProtocolMismatch.clientOlder:
        return SyncBanner(
          message: 'Update this app to sync with the server',
          onTap: () {},
        );
      case ProtocolMismatch.serverOlder:
        return SyncBanner(
          message: 'The server needs updating to sync with this app',
          onTap: () {},
        );
    }
  }

  Widget? _releaseBanner() {
    if (!_releaseCheck.showBanner) return null;
    return SyncBanner(
      message: 'MyTV ${_releaseCheck.available} is available',
      onTap: () => unawaited(_openLink(myTvLatestReleaseUrl)),
      onDismiss: () => unawaited(_releaseCheck.dismiss()),
    );
  }

  Widget? _webBuildBanner() {
    final update = _webBuildUpdate;
    if (!update.showBanner) return null;
    if (update.reloading) {
      return SyncBanner(message: 'Updating MyTV…', onTap: () {});
    }
    return SyncBanner(
      message: 'A new version of MyTV is available · Tap to reload',
      onTap: () => unawaited(_reloadToNewBuild()),
      onDismiss: update.dismiss,
    );
  }

  Future<void> _reloadToNewBuild({bool evenIfCurrent = false}) async {
    try {
      await _webBuildUpdate.reload(evenIfCurrent: evenIfCurrent);
    } catch (error) {
      final host = Uri.tryParse(
        (await _serverConnectionService.stableConfig()).serverBaseUrl,
      )?.authority;
      _showMessage(
        "Couldn't download the new version of MyTV. "
        '${describeReloadFailure(error, host == null || host.isEmpty ? 'this address' : host)}',
      );
    }
  }

  /// Loads the household inbox for the profile [data] shows. There is one
  /// only with a server, for a profile the server has; while the server
  /// cannot be reached it shows the copy from the last load.
  Future<void> _refreshHouseholdInbox(HomeSnapshot data) {
    return _householdInbox.refresh(
      profileId: data.session.activeProfileId,
      access: _householdInboxAccess(data),
    );
  }

  HouseholdInboxAccess _householdInboxAccess(HomeSnapshot data) {
    final session = data.session;
    final profileId = session.activeProfileId;
    // A kept copy does not sync, so what an accept creates would never
    // arrive here. A private profile has an inbox: it accepts on the
    // device.
    if (data.config.serverBaseUrl.trim().isEmpty ||
        session.waitingToJoinProfileIds.contains(profileId) ||
        data.keptOnDevice) {
      return HouseholdInboxAccess.none;
    }
    return session.instanceId.isEmpty
        ? HouseholdInboxAccess.offline
        : HouseholdInboxAccess.online;
  }

  /// Called when anything finds the server unreachable. Reloads without
  /// contacting the server, so the banner and the inbox switch to offline
  /// together; the next sync that gets through switches them back.
  void _markServerUnreachable() {
    _serverConnectionService.forget();
    if (_homeSnapshotService == null) return;
    // Already shown as offline: nothing to switch.
    if (_lastSnapshot?.session.instanceId.isEmpty ?? false) return;
    _refreshSnapshot(offline: true);
  }

  /// The household inbox from the server. The server marks what the
  /// profile already has, except for a private profile, whose lists only
  /// this device has, so it marks them here.
  Future<List<Map<String, Object?>>> _fetchHouseholdInbox() async {
    final rows = await _withSyncClient(
      (client) => client.fetchHouseholdInbox(),
    );
    if (!await _activeProfileIsPrivate()) return rows;
    final marked = <Map<String, Object?>>[];
    for (final row in rows) {
      final item = HouseholdInboxItem.fromJson(row);
      if (item == null) continue;
      marked.add((await _shareImportService.markExisting(item)).toJson());
    }
    return marked;
  }

  /// Accepts on the server, which creates the recommendations. A private
  /// profile's lists are on this device, so it imports here with the same
  /// rules and then tells the server the send was received. If that report
  /// is lost the send is listed again, and accepting it again adds nothing.
  Future<HouseholdAcceptResult> _acceptHouseholdSend(
    HouseholdInboxItem item,
  ) async {
    // Settled first, so an import is not left waiting on a server that
    // turns out to be unreachable.
    final client = await _buildSyncClient();
    if (!await _activeProfileIsPrivate()) {
      return client.acceptHouseholdInboxItem(item.id);
    }
    final result = await _shareImportService.importHouseholdSend(item);
    await client.reportHouseholdSendReceived(item.id);
    return result;
  }

  /// Accepting creates the recommendations: on the server, which a sync
  /// then brings here, or on this device for a private profile.
  Future<void> _acceptHouseholdInboxItem(HouseholdInboxItem item) async {
    final HouseholdAcceptResult? result;
    try {
      result = await _householdInbox.acceptItem(item);
    } catch (e) {
      _showHouseholdActionError('accept', e);
      return;
    }
    if (result == null) return;
    _showMessage(householdAcceptMessage(result));
    try {
      await _synchronizeNow();
    } catch (e) {
      // They arrive with the next sync.
      debugPrint('Sync after household accept failed: $e');
    }
    _refreshSnapshot();
  }

  Future<void> _declineHouseholdInboxItem(HouseholdInboxItem item) async {
    try {
      if (await _householdInbox.declineItem(item)) {
        _showMessage('Declined recommendation');
      }
    } catch (e) {
      _showHouseholdActionError('decline', e);
    }
  }

  void _showHouseholdActionError(String action, Object error) {
    _showMessage(
      householdActionError(
        action,
        error,
        reason: error is SyncClientException ? error.message : '$error',
      ),
    );
    // Unreachable, the whole app goes offline. A refusal usually means the
    // send was handled elsewhere, so reload the list.
    if (error is HouseholdInboxUnreachable) {
      _markServerUnreachable();
      return;
    }
    final data = _lastSnapshot;
    if (data != null) unawaited(_refreshHouseholdInbox(data));
  }

  /// Adds [name] as a streaming source that is on, from a Where to watch
  /// dialog.
  Future<void> _addStreamingSource(String name) => _createLocalSource(
    name: name,
    type: 'streaming',
    networkName: null,
    aliasForSourceId: null,
    providedBySourceId: null,
    suspendedAt: null,
  );

  /// Runs [action] with a client for the server.
  Future<T> _withSyncClient<T>(
    Future<T> Function(SyncClient client) action,
  ) async => action(await _buildSyncClient());

  /// A client for the settled server only (see
  /// [ServerConnectionService.settledClient]).
  Future<SyncClient> _buildSyncClient() async {
    final deviceId = await _deviceIdFuture;
    return SyncClient(
      server: await _serverConnectionService.settledClient(),
      deviceId: deviceId,
      deviceName: await _deviceIdentityService.getDeviceName(),
      profileIdProvider: _getStoredActiveProfileId,
    );
  }

  String _profileShareLabel(String name, String? ownerDeviceName) {
    final deviceName = ownerDeviceName?.trim();
    if (deviceName != null && deviceName.isNotEmpty) {
      return '$name ($deviceName)';
    }
    return name;
  }

  Widget _buildRecsTab(HomeSnapshot data) {
    final pageFilter = _pageFilterFor(data, FilterPage.recs);
    return RecsTabContent(
      recommendations: filterRecommendations(
        data.recommendations,
        data.recommenders,
        pageFilter.filter,
      ),
      filterButton: pageFilter.button,
      onClearFilter: pageFilter.onClear,
      shows: data.shows,
      sources: data.sources,
      posterUrlForPath: _tmdbService.posterUrlForPath,
      recommendedBy: _recommendedBy(data),
      searchShows: _searchShowsIfConfigured,
      onSaveRecommendation: _saveRecommendation,
      onAcceptRecommendation: _acceptRecommendation,
      onDeleteRecommendation: _deleteRecommendation,
      onMissingDetails: _recommendationDetails.request,
      onFindOnTmdb: _findRecommendationOnTmdb,
      onShare: _shareFromRecs,
      onOpenFriendNetwork: ([draft]) =>
          _showFriendNetworkSheet(data.session, draft),
      checkShareCode: _shareImportService.check,
      importShareCode: _importShareCode,
      checkFriendInvite: _shareImportService.checkFriendInvite,
      onAddSource: _addStreamingSource,
      householdInbox: _householdInbox.items,
      householdInboxOffline: _householdInbox.offline,
      onAcceptInboxItem: (item) => unawaited(_acceptHouseholdInboxItem(item)),
      onDeclineInboxItem: (item) => unawaited(_declineHouseholdInboxItem(item)),
      profileButton: _buildProfileChooser(data),
    );
  }

  Widget _buildSettingsTab(HomeSnapshot data) {
    return SettingsTab(
      data: data,
      useHouseholdSources: data.useHouseholdSources,
      searchForMatchesWhenAddingShows: data.searchForMatchesWhenAddingShows,
      loadHouseholdSourcesStatus: () async {
        final profile = _activeProfile(data);
        if (profile == null) throw StateError('No profile is active.');
        return _householdSources.status(profile);
      },
      onHouseholdSourcesChanged: _setHouseholdSources,
      onSearchForMatchesWhenAddingShowsChanged: (value) =>
          unawaited(_setSearchForMatches(value)),
      onOpenLocalConfiguration: _openLocalConfiguration,
      onOpenManageData: _openManageData,
      profileButton: _buildProfileChooser(data),
      profileName: _activeProfileName(data.session) ?? 'User',
      refreshingShowData: _refreshingShowData,
      showRefreshSpinner: _showRefreshSpinner,
      onRefreshShowData: () => unawaited(_refreshShowDataNow()),
      onManageSources: _openSourcesPage,
      onOpenLink: _openLink,
      webBuildUpdate: _webBuildUpdate,
      releaseCheck: _releaseCheck,
      onOpenStorageRisk: _storageRiskOpener(data),
      onOpenCertificatePanel: _serverCertificate == null
          ? null
          : () => _openCertificatePanel(forInstall: false),
      onOpenDeviceSetup: _deviceSetupAddress == null ? null : _openDeviceSetup,
    );
  }

  /// Asks the configured server for its Caddy's certificate and the web
  /// build's HTTPS address, once for each server address and again when the
  /// app is resumed or Settings is opened, since the server may have a new
  /// certificate or have been unreachable before. Called while building; the
  /// answer comes with a rebuild.
  void _checkServerHttps(String serverBaseUrl) {
    if (serverBaseUrl == _httpsAskedOf) return;
    _httpsAskedOf = serverBaseUrl;
    if (serverBaseUrl.trim().isEmpty) {
      _serverCertificate = null;
      _deviceSetupAddress = null;
      _serverBuild = null;
      _httpsAnsweredFor = serverBaseUrl;
      return;
    }
    unawaited(() async {
      ServerHttps? found;
      try {
        found = await ServerHttps.fetch(
          await _serverConnectionService.settledClient(),
        );
      } catch (error) {
        debugPrint('Reading the server\'s HTTPS failed: $error');
      }
      if (!mounted || _httpsAskedOf != serverBaseUrl) return;
      setState(() {
        _serverCertificate = found?.certificate;
        _deviceSetupAddress = found?.flutterWebAddress;
        _serverBuild = found?.serverBuild;
        _httpsAnsweredFor = serverBaseUrl;
      });
    }());
  }

  void _openDeviceSetup() {
    final address = _deviceSetupAddress;
    if (address == null) return;
    unawaited(
      showDialog<void>(
        context: context,
        barrierColor: Colors.black38,
        builder: (context) => DeviceSetupDialog(
          address: address,
          serverName: _lastSnapshot?.session.serverName,
          serverBuild: _serverBuild,
          hasCertificate: _serverCertificate != null,
        ),
      ),
    );
  }

  /// A browser tab on the HTTPS address starts at the install checklist,
  /// with or without a profile, until the user chooses to use MyTV in the
  /// tab. With a profile it is most often a phone back for a new
  /// certificate whose browser shares the installed app's storage (Android),
  /// which the checklist sends back to the installed app. The choice is
  /// remembered in the app's settings, which Clear Device Data empties.
  bool _installChecklistDue(HomeSnapshot data) =>
      kIsWeb &&
      Uri.base.scheme == 'https' &&
      !runningAsInstalledApp &&
      !_usingBrowserTab &&
      !data.usingBrowserTab;

  Future<void> _useBrowserTab() async {
    setState(() => _usingBrowserTab = true);
    await LocalDatabase.instance.setSetting(
      key: HomeSnapshotService.usingBrowserTabKey,
      value: 'true',
    );
    _refreshSnapshot();
  }

  /// The first screen links to the certificate panel only in a browser on
  /// the HTTPS address, where a device is about to install the web build,
  /// and only when the server's Caddy has a certificate to install.
  bool get _certificateLinkOnFirstScreen =>
      kIsWeb && Uri.base.scheme == 'https' && _serverCertificate != null;

  void _openCertificatePanel({required bool forInstall}) {
    final opened = _serverCertificate;
    if (opened == null) return;
    _pushLivePage(
      (data) => CertificatePanelPage(
        // Should the server stop answering while the page is open, it keeps
        // the certificate it opened with.
        certificate: _serverCertificate ?? opened,
        forInstall: forInstall,
      ),
    );
  }

  Future<void> _requestPersistentStorage() async {
    final kept = await requestPersistentStorage();
    if (mounted) setState(() => _storageKept = kept);
  }

  /// Why the active profile has no copy on a server, or null when it syncs.
  /// Reachability does not count: a profile that syncs while offline still
  /// has the server's copy of everything synced so far.
  UnsyncedReason? _unsyncedReason(HomeSnapshot data) {
    final session = data.session;
    if (data.config.serverBaseUrl.trim().isEmpty) {
      return UnsyncedReason.noServer;
    }
    if (session.waitingToJoinProfileIds.contains(session.activeProfileId)) {
      return UnsyncedReason.waitingToJoin;
    }
    if (session.deviceOnlyProfileIds.contains(session.activeProfileId)) {
      return UnsyncedReason.privateProfile;
    }
    if (data.keptOnDevice) return UnsyncedReason.keptOnDevice;
    return null;
  }

  /// Only a device whose storage the browser may clear and whose profile
  /// has no server copy gets the note, since either one alone loses
  /// nothing.
  VoidCallback? _storageRiskOpener(HomeSnapshot data) {
    final opened = _unsyncedReason(data);
    if (_storageKept != false || opened == null) return null;
    return () => _pushLivePage(
      (data) => StorageRiskPage(
        profileName: _activeProfileName(data.session) ?? 'This profile',
        // Should the profile start syncing while the page is open, the
        // page keeps its text until closed rather than going blank.
        reason: _unsyncedReason(data) ?? opened,
        installedApp: runningAsInstalledApp,
      ),
    );
  }

  HouseholdSourcesService get _householdSources => HouseholdSourcesService(
    database: LocalDatabase.instance,
    bootstrapService: _bootstrapService!,
  );

  AppProfile? _activeProfile(HomeSnapshot data) =>
      _sessionProfileService.activeProfileFor(
        data.session,
        _activeProfileId ?? data.session.activeProfileId,
      );

  /// Runs after the Settings confirmation: joins ([use]) or leaves the
  /// household source list, with what leaving does with the profile's own
  /// list. Returns whether it was saved; on failure it says so and the
  /// confirmation stays open, as on the web. When this device has no copy
  /// of the list to merge or copy, the server makes it, and a sync brings
  /// it before the confirmation closes; one that cannot run leaves it for
  /// the next.
  Future<bool> _setHouseholdSources(bool use, String? leave) async {
    final data = _lastSnapshot;
    final profile = data == null ? null : _activeProfile(data);
    if (profile == null) return false;
    return _changeHouseholdSources(profile, use, leave);
  }

  Future<bool> _changeHouseholdSources(
    AppProfile profile,
    bool use,
    String? leave,
  ) async {
    final bool serverMakesIt;
    try {
      serverMakesIt = use
          ? await _householdSources.join(profile)
          : await _householdSources.leave(profile, leave ?? 'restore');
    } catch (e) {
      debugPrint('Household sources change failed: $e');
      _showMessage('Failed to update household sources. Try again.');
      return false;
    }
    if (serverMakesIt) {
      try {
        await _synchronizeNow();
      } on Object catch (e) {
        debugPrint('Sync after household sources change failed: $e');
      }
    } else {
      _requestOpportunisticSync();
    }
    _refreshSnapshot();
    return true;
  }

  /// A device-only profile's Replace: its data, then the profile itself, in
  /// one transaction so a failure leaves both as they were.
  Future<BackupMergeResult> _replaceProfileOnDevice(
    String profileId,
    Map<String, Object?> backup,
  ) => LocalDatabase.instance.transaction(() async {
    final result = await replaceProfileOnDevice(
      database: LocalDatabase.instance,
      profileId: profileId,
      backup: backup,
    );
    await restoreBackupProfile(
      sessions: _bootstrapService!,
      profileId: profileId,
      backup: backup,
    );
    return result;
  });

  /// Saves the active profile's Search for Matches: synced like its name
  /// for a profile on the server, kept here for one on this device alone.
  Future<void> _setSearchForMatches(bool value) async {
    final data = _lastSnapshot;
    final profile = data == null ? null : _activeProfile(data);
    if (data == null || profile == null) return;
    if (data.session.deviceOnlyProfileIds.contains(profile.id)) {
      await _bootstrapService!.saveLocalSearchForMatches(profile.id, value);
    } else {
      await _bootstrapService!.saveServerSearchForMatches(profile, value);
      _requestOpportunisticSync();
    }
    _refreshSnapshot();
  }
}
