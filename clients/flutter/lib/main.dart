// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/material.dart';

import 'src/auth/auth_service.dart';
import 'src/config/client_config.dart';
import 'src/config/config_precedence_service.dart';
import 'src/contacts/contact_dialogs.dart';
import 'src/contacts/contact_mutation_service.dart';
import 'src/device/device_identity_service.dart';
import 'src/discovery/server_discovery_service.dart';
import 'src/home/home_snapshot.dart';
import 'src/home/home_snapshot_service.dart';
import 'src/home/library_tab_content.dart';
import 'src/home/recs_tab_content.dart';
import 'src/home/watch_now_tab_content.dart';
import 'src/legal/mytv_legal.dart';
import 'src/local/local_database.dart';
import 'src/local/local_models.dart';
import 'src/recommendations/recommendation_dialogs.dart';
import 'src/recommendations/recommendation_mutation_service.dart';
import 'src/scheduler/task_error_policy.dart';
import 'src/scheduler/scheduler_service.dart';
import 'src/security/secure_settings_service.dart';
import 'src/server/server_connection_service.dart';
import 'src/server/server_status_banner.dart';
import 'src/shows/library_ordering.dart';
import 'src/theme/mytv_theme.dart';
import 'src/shows/show_dialogs.dart';
import 'src/shows/show_mutation_service.dart';
import 'src/shows/show_payload_helper.dart';
import 'src/sources/source_dialogs.dart';
import 'src/sources/source_helper.dart';
import 'src/sources/source_mutation_service.dart';
import 'src/settings/device_settings_dialogs.dart';
import 'src/settings/device_settings_service.dart';
import 'src/settings/settings_tab.dart';
import 'src/session/local_profile_dialogs.dart';
import 'src/session/profile_setup_content.dart';
import 'src/session/session_bootstrap.dart';
import 'src/session/session_models.dart';
import 'src/session/session_profile_service.dart';
import 'src/sync/local_sync_service.dart';
import 'src/sync/opportunistic_sync_service.dart';
import 'src/sync/sync_client.dart';
import 'src/sync/sync_orchestrator.dart';
import 'src/tmdb/tmdb_models.dart';
import 'src/tmdb/tmdb_key_provisioning_service.dart';
import 'src/tmdb/tmdb_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerMyTvLicense();
  runApp(const MyTvApp());
}

class MyTvApp extends StatelessWidget {
  const MyTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MyTV',
      theme: buildMyTvTheme(),
      home: const _HomeScreen(),
    );
  }
}

class _HomeScreen extends StatefulWidget {
  const _HomeScreen();

  @override
  State<_HomeScreen> createState() => _HomeScreenState();
}

class _WatchedUndoToast {
  const _WatchedUndoToast({
    required this.id,
    required this.show,
    required this.timer,
  });

  final int id;
  final LocalShow show;
  final Timer timer;
}

class _InlineStatusToast {
  const _InlineStatusToast({
    required this.id,
    required this.message,
    required this.timer,
  });

  final int id;
  final String message;
  final Timer timer;
}

class _HomeScreenState extends State<_HomeScreen> with WidgetsBindingObserver {
  static const _watchedSyncDebounceDelay = Duration(milliseconds: 500);

  final _serverUrlController = TextEditingController();
  final _deviceNameController = TextEditingController();
  final _tmdbApiKeyController = TextEditingController();
  final _tmdbWatchRegionController = TextEditingController();
  late final AuthService _authService;
  late final DeviceIdentityService _deviceIdentityService;
  late final SchedulerService _schedulerService;
  late final SecureSettingsService _secureSettingsService;
  late final DeviceSettingsService _deviceSettingsService;
  late final ServerDiscoveryService _serverDiscoveryService;
  late final ServerConnectionService _serverConnectionService;
  late final ShowMutationService _showMutationService;
  late final RecommendationMutationService _recommendationMutationService;
  late final ContactMutationService _contactMutationService;
  late final SourceMutationService _sourceMutationService;
  late final SessionProfileService _sessionProfileService;
  late final SyncOrchestrator _syncOrchestrator;
  late final OpportunisticSyncService _opportunisticSyncService;
  late final TmdbService _tmdbService;
  HomeSnapshotService? _homeSnapshotService;
  SessionBootstrapService? _bootstrapService;
  late Future<HomeSnapshot> _snapshotFuture;
  HomeSnapshot? _lastSnapshot;
  late final Future<String> _deviceIdFuture;
  String? _activeProfileId;
  bool _useMdnsDiscovery = true;
  bool _savingConfig = false;
  bool _isResettingDevice = false;
  bool _isSyncing = false;
  bool _evaluatingScheduledTasks = false;
  bool _discoveringServers = false;
  int _selectedTabIndex = 0;
  int _libraryBucketIndex = 0;
  bool _libraryFilterNewOnly = false;
  int _nextUndoToastId = 0;
  int _nextStatusToastId = 0;
  bool _hasHydratedUiFromSnapshot = false;
  List<DiscoveredServer> _discoveredServers = const [];
  final List<_WatchedUndoToast> _watchedUndoToasts = <_WatchedUndoToast>[];
  final List<_InlineStatusToast> _inlineStatusToasts = <_InlineStatusToast>[];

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
    _authService = AuthService(database: LocalDatabase.instance);
    _deviceIdentityService = DeviceIdentityService(
      database: LocalDatabase.instance,
    );
    _schedulerService = SchedulerService(database: LocalDatabase.instance);
    _secureSettingsService = SecureSettingsService();
    _serverDiscoveryService = const ServerDiscoveryService();
    _serverConnectionService = ServerConnectionService(
      database: LocalDatabase.instance,
      discoveryService: _serverDiscoveryService,
    );
    _deviceSettingsService = DeviceSettingsService(
      database: LocalDatabase.instance,
      secureSettings: _secureSettingsService,
      authService: _authService,
      schedulerService: _schedulerService,
      serverConnectionService: _serverConnectionService,
    );
    _syncOrchestrator = SyncOrchestrator(
      database: LocalDatabase.instance,
      authService: _authService,
      deviceIdProvider: () => _deviceIdFuture,
      profileIdProvider: _getStoredActiveProfileId,
      serverConnectionService: _serverConnectionService,
    );
    _opportunisticSyncService = OpportunisticSyncService(
      synchronize: _performSyncNow,
    );
    _tmdbService = TmdbService(secureSettings: _secureSettingsService);
    _showMutationService = ShowMutationService(
      database: LocalDatabase.instance,
      tmdbService: _tmdbService,
      profileIdProvider: _getStoredActiveProfileId,
    );
    _recommendationMutationService = RecommendationMutationService(
      database: LocalDatabase.instance,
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
    _sessionProfileService = SessionProfileService(
      bootstrapServiceProvider: () => _bootstrapService!,
    );
    _deviceIdFuture = _deviceIdentityService.getOrCreateDeviceId();
    _snapshotFuture = _initializeAndLoad();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _evaluateScheduledTasks();
      _requestOpportunisticSync();
    }
  }

  Future<HomeSnapshot> _initializeAndLoad() async {
    await LocalDatabase.instance.initialize();
    await _authService.initialize();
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
      authState: _authService.currentState,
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

    return _loadSnapshot();
  }

  Future<void> _evaluateScheduledTasks() async {
    if (_evaluatingScheduledTasks) {
      return;
    }

    _evaluatingScheduledTasks = true;
    final dueTasks = await _schedulerService.checkDueAndReturn();

    try {
      for (final task in dueTasks) {
        try {
          switch (task.id) {
            case 'sync':
              await _handleSyncTask();
              break;
            case 'date-rollover':
              _handleDateRolloverTask();
              break;
            case 'tmdb-refresh':
              await _handleTmdbRefreshTask();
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
    } finally {
      _evaluatingScheduledTasks = false;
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
    await _opportunisticSyncService.runNow();
  }

  void _handleDateRolloverTask() {
    _refreshSnapshot();
  }

  Future<void> _handleTmdbRefreshTask() async {
    if (!await _hasStoredActiveProfile()) {
      return;
    }
    final updatedCount = await _showMutationService
        .refreshTmdbMetadataForActiveProfile();

    if (updatedCount <= 0) {
      return;
    }

    _refreshSnapshot();
  }

  Future<String?> _getStoredActiveProfileId() async {
    return LocalDatabase.instance.getSetting('session.activeProfileId');
  }

  Future<bool> _hasStoredActiveProfile() async {
    final activeProfileId = await _getStoredActiveProfileId();
    return activeProfileId != null && activeProfileId.isNotEmpty;
  }

  Future<void> _synchronizeNow() async {
    await _opportunisticSyncService.runNow(
      bypassBackoff: true,
      suppressOfflineErrors: false,
    );
  }

  Future<void> _performSyncNow() async {
    if (!await _hasStoredActiveProfile()) {
      return;
    }
    await _syncOrchestrator.synchronizeNow();
    if (_homeSnapshotService != null) {
      _refreshSnapshot();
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
    for (final toast in _watchedUndoToasts) {
      toast.timer.cancel();
    }
    for (final toast in _inlineStatusToasts) {
      toast.timer.cancel();
    }
    _opportunisticSyncService.dispose();
    _bootstrapService?.dispose();
    _serverUrlController.dispose();
    _deviceNameController.dispose();
    _tmdbApiKeyController.dispose();
    _tmdbWatchRegionController.dispose();
    super.dispose();
  }

  Future<HomeSnapshot> _loadSnapshot() async {
    return _homeSnapshotService!.load();
  }

  void _refreshSnapshot({VoidCallback? updateState}) {
    if (!mounted) {
      return;
    }

    setState(() {
      updateState?.call();
      _snapshotFuture = _loadSnapshot();
    });
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _buildWatchedUndoToastStack() {
    if (_watchedUndoToasts.isEmpty && _inlineStatusToasts.isEmpty) {
      return const SizedBox.shrink();
    }

    return Positioned(
      left: 16,
      right: 16,
      bottom: 16,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final toast in _watchedUndoToasts)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Material(
                  elevation: 6,
                  borderRadius: BorderRadius.circular(8),
                  color: Theme.of(context).colorScheme.inverseSurface,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Marked "${toast.show.title}" watched.',
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onInverseSurface,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            _dismissWatchedUndoToast(toast.id);
                            unawaited(_undoMarkShowWatched(toast.show));
                          },
                          child: const Text('Undo'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            for (final toast in _inlineStatusToasts)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Material(
                  elevation: 6,
                  borderRadius: BorderRadius.circular(8),
                  color: Theme.of(context).colorScheme.inverseSurface,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        toast.message,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onInverseSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showInlineStatusToast(String message) {
    final id = _nextStatusToastId++;
    late final Timer timer;
    timer = Timer(const Duration(seconds: 3), () {
      _dismissInlineStatusToast(id);
    });

    setState(() {
      _inlineStatusToasts.add(
        _InlineStatusToast(id: id, message: message, timer: timer),
      );
    });
  }

  void _dismissInlineStatusToast(int id) {
    if (!mounted) return;

    setState(() {
      final index = _inlineStatusToasts.indexWhere((toast) => toast.id == id);
      if (index < 0) return;
      final toast = _inlineStatusToasts.removeAt(index);
      toast.timer.cancel();
    });
  }

  void _showWatchedUndoToast(LocalShow previousShow) {
    final id = _nextUndoToastId++;
    late final Timer timer;
    timer = Timer(const Duration(seconds: 6), () {
      _dismissWatchedUndoToast(id);
    });

    setState(() {
      _watchedUndoToasts.add(
        _WatchedUndoToast(id: id, show: previousShow, timer: timer),
      );
    });
  }

  void _dismissWatchedUndoToast(int id) {
    if (!mounted) return;

    setState(() {
      final index = _watchedUndoToasts.indexWhere((toast) => toast.id == id);
      if (index < 0) return;
      final toast = _watchedUndoToasts.removeAt(index);
      toast.timer.cancel();
    });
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
          ? _tmdbService.searchShows
          : null,
      fetchShowBundle: _tmdbService.fetchShowBundle,
    );

    if (request == null) return;
    await _createLocalShow(
      title: request.title,
      service: request.service,
      status: request.status,
      tmdbBundle: request.tmdbBundle,
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Show created locally and queued for sync.'),
        ),
      );
    }
  }

  Future<void> _showUpdateProgressDialog(LocalShow show) async {
    final data = await _snapshotFuture;
    if (!mounted) return;

    final request = await showUpdateProgressDialog(
      context: context,
      show: show,
      sources: data.sources,
    );

    if (request == null) return;
    await _maybeCreateServiceSource(request.service, data.sources);
    await _updateLocalShow(
      show,
      title: show.title,
      service: request.service,
      status: request.status,
      isArchived: false,
      payloadUpdates: request.payloadUpdates,
    );

    if (mounted) {
      _showMessage('Show progress updated locally and queued for sync.');
    }
  }

  Future<void> _showArchiveShowDialog(LocalShow show) async {
    await _showReviewOrArchiveDialog(show, reviewOnly: false);
  }

  Future<void> _showReviewShowDialog(LocalShow show) async {
    await _showReviewOrArchiveDialog(show, reviewOnly: true);
  }

  Future<void> _showReviewOrArchiveDialog(
    LocalShow show, {
    required bool reviewOnly,
  }) async {
    final request = await showArchiveShowDialog(
      context: context,
      show: show,
      reviewOnly: reviewOnly,
    );

    if (request == null) return;
    await _updateLocalShow(
      show,
      title: show.title,
      service: show.service,
      status: request.status,
      isArchived: request.isArchived,
      payloadUpdates: request.payloadUpdates,
    );

    if (mounted) {
      _showMessage(
        reviewOnly
            ? 'Review saved locally and queued for sync.'
            : 'Show archived locally and queued for sync.',
      );
    }
  }

  Future<void> _restoreShow(LocalShow show) async {
    await _updateLocalShow(
      show,
      title: show.title,
      service: show.service,
      status: 'watching',
      isArchived: false,
    );

    if (mounted) {
      _showMessage('Show restored locally and queued for sync.');
    }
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

  Future<void> _confirmDeleteShow(LocalShow show) async {
    final confirmed = await confirmDeleteShowDialog(
      context: context,
      show: show,
    );

    if (!confirmed) return;
    await _deleteLocalShow(show);

    _showMessage('Show deleted locally and queued for sync.');
  }

  Future<void> _createLocalShow({
    required String title,
    required String? service,
    required String status,
    TmdbShowBundle? tmdbBundle,
  }) async {
    await _showMutationService.createShow(
      title: title,
      service: service,
      status: status,
      tmdbBundle: tmdbBundle,
    );

    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  Future<void> _updateLocalShow(
    LocalShow show, {
    required String title,
    required String? service,
    required String status,
    required bool isArchived,
    Map<String, Object?> payloadUpdates = const <String, Object?>{},
    Duration? syncDebounceDelay,
  }) async {
    await _showMutationService.updateShow(
      show,
      title: title,
      service: service,
      status: status,
      isArchived: isArchived,
      payloadUpdates: payloadUpdates,
    );

    _refreshSnapshot();
    _requestOpportunisticSync(initialDebounceDelay: syncDebounceDelay);
  }

  Future<void> _deleteLocalShow(LocalShow show) async {
    await _showMutationService.deleteShow(show);

    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  Future<void> _showCreateSourceDialog() async {
    final request = await showCreateSourceDialog(context: context);

    if (request == null) return;
    await _createLocalSource(
      name: request.name,
      type: request.type,
      networkName: request.networkName,
      aliasForSourceId: request.aliasForSourceId,
      providedBySourceId: request.providedBySourceId,
      suspendedAt: request.suspendedAt,
    );

    if (mounted) {
      _showMessage('Source created locally and queued for sync.');
    }
  }

  Future<void> _showEditSourceDialog(LocalSource source) async {
    final request = await showEditSourceDialog(
      context: context,
      source: source,
    );

    if (request == null) return;
    await _updateLocalSource(
      source,
      name: request.name,
      type: request.type,
      networkName: request.networkName,
      aliasForSourceId: request.aliasForSourceId,
      providedBySourceId: request.providedBySourceId,
      suspendedAt: request.suspendedAt,
      isActive: source.isActive,
    );

    if (mounted) {
      _showMessage('Source updated locally and queued for sync.');
    }
  }

  Future<void> _createLocalSource({
    required String name,
    required String type,
    required String? networkName,
    required String? aliasForSourceId,
    required String? providedBySourceId,
    required String? suspendedAt,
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
    required String? suspendedAt,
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

  Future<void> _toggleSourceActive(LocalSource source) async {
    await _updateLocalSource(
      source,
      name: source.name,
      type: source.type,
      networkName: source.networkName,
      aliasForSourceId: source.aliasForSourceId,
      providedBySourceId: source.providedBySourceId,
      suspendedAt: source.suspendedAt,
      isActive: !source.isActive,
    );

    _showMessage(
      source.isActive
          ? 'Source disabled locally and queued for sync.'
          : 'Source enabled locally and queued for sync.',
    );
  }

  Future<void> _confirmDeleteSource(LocalSource source) async {
    final confirmed = await confirmDeleteSourceDialog(
      context: context,
      source: source,
    );

    if (!confirmed) return;
    await _sourceMutationService.deleteSource(source);

    _refreshSnapshot();
    _requestOpportunisticSync();
    _showMessage('Source deleted locally and queued for sync.');
  }

  Future<void> _showCreateRecommendationDialog() async {
    final request = await showCreateRecommendationDialog(
      context: context,
      searchShows: _tmdbService.searchShows,
      fetchShowBundle: _tmdbService.fetchShowBundle,
    );

    if (request == null) return;
    await _createLocalRecommendation(
      title: request.title,
      recommender: request.recommender,
      service: request.service,
      notes: request.notes,
    );

    if (mounted) {
      _showMessage('Recommendation created locally and queued for sync.');
    }
  }

  Future<void> _createLocalRecommendation({
    required String title,
    required String? recommender,
    required String? service,
    required String? notes,
  }) async {
    await _recommendationMutationService.createRecommendation(
      title: title,
      recommender: recommender,
      service: service,
      notes: notes,
    );

    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  Future<void> _confirmDeleteRecommendation(
    LocalRecommendation recommendation,
  ) async {
    final confirmed = await confirmDeleteRecommendationDialog(
      context: context,
      recommendation: recommendation,
    );

    if (!confirmed) return;
    await _recommendationMutationService.deleteRecommendation(recommendation);

    _refreshSnapshot();
    _requestOpportunisticSync();
    _showMessage('Recommendation deleted locally and queued for sync.');
  }

  Future<void> _acceptRecommendation(LocalRecommendation recommendation) async {
    await _recommendationMutationService.acceptRecommendation(recommendation);

    _refreshSnapshot(
      updateState: () {
        _selectedTabIndex = 1;
        _libraryBucketIndex = 0;
      },
    );
    _requestOpportunisticSync();
    _showMessage('Accepted "${recommendation.title}" into Library.');
  }

  Future<void> _showCreateContactDialog() async {
    final request = await showCreateContactDialog(context: context);

    if (request == null) return;
    await _createLocalContact(
      name: request.name,
      friendProfileId: request.friendProfileId,
      secret: request.secret,
    );

    if (mounted) {
      _showMessage('Contact created locally and queued for sync.');
    }
  }

  Future<void> _showEditContactDialog(LocalContact contact) async {
    final request = await showEditContactDialog(
      context: context,
      contact: contact,
    );

    if (request == null) return;
    await _updateLocalContact(
      contact,
      name: request.name,
      friendProfileId: request.friendProfileId,
      secret: request.secret,
    );

    if (mounted) {
      _showMessage('Contact updated locally and queued for sync.');
    }
  }

  Future<void> _createLocalContact({
    required String name,
    required String? friendProfileId,
    required String? secret,
  }) async {
    await _contactMutationService.createContact(
      name: name,
      friendProfileId: friendProfileId,
      secret: secret,
    );

    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  Future<void> _updateLocalContact(
    LocalContact contact, {
    required String name,
    required String? friendProfileId,
    required String? secret,
  }) async {
    await _contactMutationService.updateContact(
      contact,
      name: name,
      friendProfileId: friendProfileId,
      secret: secret,
    );

    _refreshSnapshot();
    _requestOpportunisticSync();
  }

  Future<void> _confirmDeleteContact(LocalContact contact) async {
    final confirmed = await confirmDeleteContactDialog(
      context: context,
      contact: contact,
    );

    if (!confirmed) return;
    await _contactMutationService.deleteContact(contact);

    _refreshSnapshot();
    _requestOpportunisticSync();
    _showMessage('Contact deleted locally and queued for sync.');
  }

  Future<void> _showEditRecommendationDialog(
    LocalRecommendation recommendation,
  ) async {
    final request = await showEditRecommendationDialog(
      context: context,
      recommendation: recommendation,
    );

    if (request == null) return;
    await _updateLocalRecommendation(
      recommendation,
      title: request.title,
      recommender: request.recommender,
      service: request.service,
      notes: request.notes,
    );

    if (mounted) {
      _showMessage('Recommendation updated locally and queued for sync.');
    }
  }

  Future<void> _updateLocalRecommendation(
    LocalRecommendation recommendation, {
    required String title,
    required String? recommender,
    required String? service,
    required String? notes,
  }) async {
    await _recommendationMutationService.updateRecommendation(
      recommendation,
      title: title,
      recommender: recommender,
      service: service,
      notes: notes,
    );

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
      if (session.canProvideTmdbKey) {
        await _provisionTmdbKeyIfEmpty(showStoredMessage: true);
      }
      setState(() {
        if (switchToHome) {
          _selectedTabIndex = 0;
        }
        _activeProfileId = session.activeProfileId;
        _hasHydratedUiFromSnapshot = false;
        _snapshotFuture = _homeSnapshotService!.load(sessionOverride: session);
      });
      if (session.profiles.isEmpty) {
        _showMessage(
          'Connected to ${session.serverName}, but no profiles are available yet.',
        );
      }
    } on Object catch (error) {
      if (mounted) {
        _showMessage(_serverConnectErrorMessage(error));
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

  String _serverConnectErrorMessage(Object error) {
    if (error is TimeoutException) {
      return 'Could not connect to the server before the request timed out.';
    }
    if (error is ServerIdentityMismatchException) {
      return 'This address answered as a different MyTV server. Check the server address and try again.';
    }
    return 'Could not connect to the server: $error';
  }

  TmdbKeyProvisioningService _tmdbKeyProvisioningService() {
    return TmdbKeyProvisioningService(
      authState: _authService.currentState,
      secureSettings: _secureSettingsService,
      serverConnectionService: _serverConnectionService,
    );
  }

  Future<TmdbKeyProvisioningResult> _provisionTmdbKeyIfEmpty({
    bool showStoredMessage = false,
  }) async {
    final result = await _tmdbKeyProvisioningService().provisionIfEmpty();
    if (result == TmdbKeyProvisioningResult.stored) {
      final key = await _secureSettingsService.readTmdbApiKey();
      _tmdbApiKeyController.text = key ?? '';
      if (showStoredMessage) {
        _showMessage('TMDB API key copied from server.');
      }
    }
    return result;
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

    _tmdbApiKeyController.clear();
    _refreshSnapshot();
    _showMessage('TMDB API key removed from this device.');
  }

  Future<void> _resetDeviceData() async {
    final confirmed = await confirmResetDeviceDataDialog(context: context);

    if (!confirmed) {
      return;
    }

    setState(() {
      _isResettingDevice = true;
    });

    try {
      await _deviceSettingsService.resetDeviceData();

      _bootstrapService = SessionBootstrapService(
        database: LocalDatabase.instance,
        authState: _authService.currentState,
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
      _libraryBucketIndex = 0;
      _hasHydratedUiFromSnapshot = false;
      _discoveredServers = const [];

      _refreshSnapshot();
      unawaited(_refreshDiscoveredServers());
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
    await _sessionProfileService.setActiveProfileId(profileId);
    if (mounted) {
      setState(() {
        _activeProfileId = profileId;
        _isSyncing = true;
      });
    }

    try {
      await _syncOrchestrator.bootstrapActiveProfileFromServer();
    } on Object catch (error) {
      if (mounted) {
        _showMessage(
          'Profile selected, but server data could not be loaded: $error',
        );
      }
    } finally {
      if (mounted) {
        _refreshSnapshot(
          updateState: () {
            _activeProfileId = profileId;
            _isSyncing = false;
          },
        );
      }
    }
  }

  Future<void> _showAddProfileDialog(SessionBootstrapResult session) async {
    if (!mounted) return;
    final name = await showCreateLocalProfileDialog(context: context);

    if (name == null) return;
    await _saveDeviceName();
    AppProfile profile;
    try {
      profile = await _sessionProfileService.createProfile(session, name: name);
    } on Object catch (error) {
      if (mounted) {
        _showMessage('Could not create profile: $error');
      }
      return;
    }

    _refreshSnapshot(
      updateState: () {
        _activeProfileId = profile.id;
      },
    );
    _showMessage(
      session.instanceId.isEmpty
          ? 'Local profile created.'
          : 'Local profile created and linked to this server.',
    );
  }

  Future<void> _saveDeviceName() async {
    await DeviceIdentityService(
      database: LocalDatabase.instance,
    ).setDeviceName(_deviceNameController.text);
  }

  Future<void> _showProfileChooser(SessionBootstrapResult session) async {
    final action = await showProfileChooserDialog(
      context: context,
      profiles: session.profiles,
      activeProfileId: _activeProfileId ?? session.activeProfileId,
      canEditProfile: _canEditProfile,
    );
    if (action == null) return;

    switch (action.type) {
      case ProfileChooserActionType.select:
        final profile = action.profile;
        if (profile == null) return;
        await _onActiveProfileChanged(profile.id);
        break;
      case ProfileChooserActionType.add:
        await _showAddProfileDialog(session);
        break;
      case ProfileChooserActionType.edit:
        final profile = action.profile;
        if (profile == null) return;
        await _showRenameLocalProfileDialog(session, profileOverride: profile);
        break;
    }
  }

  bool _canEditProfile(AppProfile profile) {
    return profile.id.startsWith('local-');
  }

  Future<void> _showRenameLocalProfileDialog(
    SessionBootstrapResult session, {
    AppProfile? profileOverride,
  }) async {
    final activeProfile =
        profileOverride ??
        _sessionProfileService.activeProfileFor(session, _activeProfileId);
    if (activeProfile == null) {
      return;
    }

    final action = await showRenameLocalProfileDialog(
      context: context,
      currentName: activeProfile.name,
    );

    if (action == null) return;
    if (action.type == ProfileEditActionType.delete) {
      await _confirmDeleteLocalProfile(session, profileOverride: activeProfile);
      return;
    }
    final name = action.name;
    if (name == null) return;
    await _sessionProfileService.renameLocalProfile(activeProfile, name: name);

    _refreshSnapshot();
    _showMessage('Local profile renamed.');
  }

  Future<void> _confirmDeleteLocalProfile(
    SessionBootstrapResult session, {
    AppProfile? profileOverride,
  }) async {
    final activeProfile =
        profileOverride ??
        _sessionProfileService.activeProfileFor(session, _activeProfileId);
    if (activeProfile == null) {
      return;
    }

    final confirmed = await confirmDeleteLocalProfileDialog(
      context: context,
      profileName: activeProfile.name,
    );

    if (!confirmed) return;
    final deleted = await _sessionProfileService.deleteLocalProfile(
      activeProfile,
    );

    _refreshSnapshot();
    _showMessage(
      deleted
          ? 'Local profile deleted.'
          : 'At least one local profile must remain.',
    );
  }

  Future<void> _performManualSync() async {
    if (_isSyncing) return;
    setState(() {
      _isSyncing = true;
    });
    try {
      await _synchronizeNow();
      _refreshSnapshot();
      _showMessage('Sync completed successfully.');
    } catch (e) {
      _showMessage('Sync failed: $e');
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
    const tabTitles = <String>['Watch Now', 'Library', 'Recs', 'Settings'];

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
        _scheduleUiHydration(data);
        if (_needsProfileSetup(data)) {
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
                onServerSelected: _connectToDiscoveredServer,
                onRefreshServers: _refreshDiscoveredServers,
                onConnectToServer: _connectToServerFromSetup,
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

        final hasServerBanner = data.config.serverBaseUrl.trim().isNotEmpty;
        // Tabs that have been ported to the web look draw their own in-page
        // header (profile, title, actions) and edge-to-edge section headers,
        // so they get no app bar title row and no outer padding. The rest
        // keep the app bar until their visual pass.
        final usesPageHeader = _selectedTabIndex == 0;
        final showAppBarRow = !usesPageHeader;

        return Scaffold(
          appBar: PreferredSize(
            preferredSize: Size.fromHeight(
              (showAppBarRow ? kToolbarHeight : 0) +
                  (hasServerBanner ? ServerStatusBanner.height : 0),
            ),
            child: SafeArea(
              bottom: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ServerStatusBanner(
                    serverBaseUrl: data.config.serverBaseUrl,
                    online: data.session.instanceId.isNotEmpty,
                  ),
                  if (showAppBarRow)
                    AppBar(
                      primary: false,
                      leading: _buildProfileChooser(data.session),
                      title: Text(tabTitles[_selectedTabIndex]),
                    ),
                ],
              ),
            ),
          ),
          body: Stack(
            children: [
              usesPageHeader
                  ? body
                  : Padding(padding: const EdgeInsets.all(16), child: body),
              _buildWatchedUndoToastStack(),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _selectedTabIndex,
            onDestinationSelected: (index) {
              setState(() {
                _selectedTabIndex = index;
              });
            },
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: 'Home',
              ),
              NavigationDestination(
                icon: Icon(Icons.video_library_outlined),
                selectedIcon: Icon(Icons.video_library),
                label: 'Library',
              ),
              NavigationDestination(
                icon: Icon(Icons.tips_and_updates_outlined),
                selectedIcon: Icon(Icons.tips_and_updates),
                label: 'Recs',
              ),
              NavigationDestination(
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
    return WatchNowTabContent(
      shows: data.shows,
      sources: data.sources,
      posterUrlForPath: _tmdbService.posterUrlForPath,
      onAddShow: _showCreateShowDialog,
      onStartWatchingNewRelease: _startWatchingNewRelease,
      onDismissNewRelease: _dismissNewRelease,
      onMarkShowWatched: _markShowWatched,
      onUpdateProgress: _showUpdateProgressDialog,
      profileButton: _buildProfileChooser(data.session, compact: true),
    );
  }

  Widget _buildProfileChooser(
    SessionBootstrapResult session, {
    bool compact = false,
  }) {
    final activeProfile = _sessionProfileService.activeProfileFor(
      session,
      _activeProfileId ?? session.activeProfileId,
    );
    final label = activeProfile?.name ?? 'Profile';

    final avatar = CircleAvatar(
      radius: compact ? 16 : null,
      backgroundColor: compact ? MyTvColors.zinc100 : null,
      foregroundColor: compact ? MyTvColors.zinc500 : null,
      child: Text(
        _profileInitials(label),
        style: TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: compact ? 13 : null,
        ),
      ),
    );
    if (compact) {
      return Tooltip(
        message: 'Switch profile',
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => _showProfileChooser(session),
          child: avatar,
        ),
      );
    }
    return IconButton(
      tooltip: 'Switch profile',
      onPressed: () => _showProfileChooser(session),
      icon: avatar,
    );
  }

  String _profileInitials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    final first = parts.first[0];
    final second = parts.length > 1 ? parts.last[0] : '';
    return (first + second).toUpperCase();
  }

  Future<void> _startWatchingNewRelease(LocalShow show) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _updateLocalShow(
      show,
      title: show.title,
      service: show.service,
      status: 'watching',
      isArchived: false,
      payloadUpdates: {'lastWatchedAt': now},
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Moved "${show.title}" into Watch Now.')),
    );
  }

  Future<void> _dismissNewRelease(LocalShow show) async {
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final latest = ShowPayloadHelper.latestAiredEpisode(
      ShowPayloadHelper.extractTmdbData(raw),
    );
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

    if (!mounted) return;
    _showMessage('Dismissed new release for "${show.title}".');
  }

  Future<void> _markShowWatched(LocalShow show) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final progressUpdates = ShowPayloadHelper.watchedProgressUpdates(
      ShowPayloadHelper.decodeObjectMap(show.rawJson),
      watchedAt: now,
    );
    final nextStatus =
        ShowPayloadHelper.asStringValue(progressUpdates['status']) ??
        'watching';
    await _updateLocalShow(
      show,
      title: show.title,
      service: show.service,
      status: nextStatus,
      isArchived: false,
      payloadUpdates: progressUpdates,
      syncDebounceDelay: _watchedSyncDebounceDelay,
    );

    if (!mounted) return;
    _showWatchedUndoToast(show);
  }

  Future<void> _undoMarkShowWatched(LocalShow previousShow) async {
    await _updateLocalShow(
      previousShow,
      title: previousShow.title,
      service: previousShow.service,
      status: previousShow.status,
      isArchived: previousShow.isArchived,
    );

    if (!mounted) return;
    _showInlineStatusToast('Restored "${previousShow.title}".');
  }

  Widget _buildLibraryTab(HomeSnapshot data) {
    final (
      active: activeShows,
      suspended: suspendedShows,
      archived: archivedShows,
    ) = LibraryOrdering.buckets(
      data.shows,
      data.sources,
    );
    final bucketShows = <List<LocalShow>>[
      activeShows,
      suspendedShows,
      archivedShows,
    ];
    final newCounts = bucketShows
        .map(
          (shows) => shows
              .where((show) => _hasUnacknowledgedContent(show, data.sources))
              .length,
        )
        .toList();

    final bucketLabels = <String>[
      'Active (${activeShows.length})',
      'Suspended (${suspendedShows.length})',
      'Archived (${archivedShows.length})',
    ];

    final selectedShows = bucketShows[_libraryBucketIndex];
    final visibleShows = _libraryFilterNewOnly
        ? selectedShows
              .where((show) => _hasUnacknowledgedContent(show, data.sources))
              .toList()
        : selectedShows;
    final usingHouseholdSources = data.useHouseholdSources;

    return LibraryTabContent(
      bucketLabels: bucketLabels,
      newCounts: newCounts,
      selectedBucketIndex: _libraryBucketIndex,
      filterNewOnly: _libraryFilterNewOnly,
      onBucketSelected: (index) {
        setState(() {
          _libraryBucketIndex = index;
          _libraryFilterNewOnly = false;
        });
      },
      onToggleNewFilter: () {
        setState(() {
          _libraryFilterNewOnly = !_libraryFilterNewOnly;
        });
      },
      visibleShows: visibleShows,
      showsSectionTitle: _libraryBucketIndex == 0
          ? 'Active Shows'
          : (_libraryBucketIndex == 1 ? 'Suspended Shows' : 'Archived Shows'),
      showsEmptyMessage: _libraryBucketIndex == 0
          ? 'Watchlist is empty.'
          : (_libraryBucketIndex == 1
                ? 'No suspended shows found.'
                : 'Archive is empty.'),
      sourcesSectionTitle: usingHouseholdSources
          ? 'Household Sources'
          : 'Local Sources',
      sourcesEmptyMessage: usingHouseholdSources
          ? 'No household sources yet. Add one to share it through this server.'
          : 'No local sources yet. Add one here to test source syncing and editing.',
      sources: data.sources,
      posterUrlForPath: _tmdbService.posterUrlForPath,
      onAddShow: _showCreateShowDialog,
      onUpdateProgress: _showUpdateProgressDialog,
      onArchiveShow: _showArchiveShowDialog,
      onReviewShow: _showReviewShowDialog,
      onRestoreShow: _restoreShow,
      onShareShow: _shareShow,
      onDeleteShow: _confirmDeleteShow,
      onAddSource: _showCreateSourceDialog,
      onEditSource: _showEditSourceDialog,
      onToggleSourceActive: _toggleSourceActive,
      onDeleteSource: _confirmDeleteSource,
    );
  }

  bool _hasUnacknowledgedContent(LocalShow show, List<LocalSource> sources) {
    final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final suspendedAt = SourceHelper.suspendedAtForShow(show, sources);
    return ShowPayloadHelper.hasNewContent(payload, since: suspendedAt);
  }

  Future<void> _shareShow(LocalShow show) async {
    final data = await _snapshotFuture;
    if (!mounted) return;

    final activeProfileId = data.session.activeProfileId;
    final recipientProfiles =
        data.session.profiles
            .where((profile) => profile.id != activeProfileId)
            .toList()
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );

    if (data.config.serverBaseUrl.trim().isEmpty ||
        data.session.instanceId.isEmpty) {
      _showMessage('Connect to a household server before sharing shows.');
      return;
    }
    if (recipientProfiles.isEmpty) {
      _showMessage('No other household profiles are available to share with.');
      return;
    }

    final recipientIds = await _showShareShowDialog(
      show: show,
      profiles: recipientProfiles,
    );
    if (recipientIds == null || recipientIds.isEmpty) return;

    SyncClient? client;
    try {
      await _synchronizeNow();
      client = await _buildSyncClient();
      final sentTo = await client.sendLocalRecommendations(
        showIds: [show.id],
        recipientProfileIds: recipientIds,
      );
      if (!mounted) return;
      _showMessage(
        'Shared "${show.title}" with $sentTo household profile${sentTo == 1 ? '' : 's'}.',
      );
    } catch (error) {
      if (!mounted) return;
      _showMessage('Unable to share "${show.title}": $error');
    } finally {
      client?.dispose();
    }
  }

  Future<SyncClient> _buildSyncClient() async {
    final config = await _serverConnectionService.requestConfig();
    final deviceId = await _deviceIdFuture;
    return SyncClient(
      baseUrl: config.serverBaseUrl,
      deviceId: deviceId,
      authTokenProvider: () async => _authService.currentState.token,
      accountIdProvider: () async => _authService.currentState.accountId,
      profileIdProvider: _getStoredActiveProfileId,
    );
  }

  Future<List<String>?> _showShareShowDialog({
    required LocalShow show,
    required List<AppProfile> profiles,
  }) {
    final selected = <String>{};
    return showDialog<List<String>>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Share Show'),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: SizedBox(
                  width: double.maxFinite,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Send "${show.title}" to household profiles.'),
                        const SizedBox(height: 12),
                        ...profiles.map((profile) {
                          final checked = selected.contains(profile.id);
                          return CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: checked,
                            title: Text(_profileShareLabel(profile)),
                            subtitle: Text(
                              profile.originKind == 'device'
                                  ? 'Device profile'
                                  : 'Server profile',
                            ),
                            onChanged: (value) {
                              setDialogState(() {
                                if (value == true) {
                                  selected.add(profile.id);
                                } else {
                                  selected.remove(profile.id);
                                }
                              });
                            },
                          );
                        }),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                  },
                  child: const Text('Cancel'),
                ),
                FilledButton.icon(
                  onPressed: selected.isEmpty
                      ? null
                      : () {
                          Navigator.of(context).pop(selected.toList());
                        },
                  icon: const Icon(Icons.ios_share),
                  label: const Text('Share'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  String _profileShareLabel(AppProfile profile) {
    final deviceName = profile.originDeviceName?.trim();
    if (deviceName != null && deviceName.isNotEmpty) {
      return '${profile.name} ($deviceName)';
    }
    return profile.name;
  }

  Widget _buildRecsTab(HomeSnapshot data) {
    return RecsTabContent(
      recommendations: data.recommendations,
      shows: data.shows,
      contacts: data.contacts,
      onAddRecommendation: _showCreateRecommendationDialog,
      onAcceptRecommendation: _acceptRecommendation,
      onEditRecommendation: _showEditRecommendationDialog,
      onDeleteRecommendation: _confirmDeleteRecommendation,
      onAddContact: _showCreateContactDialog,
      onEditContact: _showEditContactDialog,
      onDeleteContact: _confirmDeleteContact,
    );
  }

  Widget _buildSettingsTab(HomeSnapshot data) {
    return SettingsTab(
      data: data,
      serverUrlController: _serverUrlController,
      deviceNameController: _deviceNameController,
      tmdbApiKeyController: _tmdbApiKeyController,
      tmdbWatchRegionController: _tmdbWatchRegionController,
      discoveredServers: _discoveredServers,
      discoveringServers: _discoveringServers,
      useHouseholdSources: data.useHouseholdSources,
      searchForMatchesWhenAddingShows: data.searchForMatchesWhenAddingShows,
      savingConfig: _savingConfig,
      isResettingDevice: _isResettingDevice,
      isSyncing: _isSyncing,
      onUseHouseholdSourcesChanged: _setUseHouseholdSources,
      onSearchForMatchesWhenAddingShowsChanged:
          _setSearchForMatchesWhenAddingShows,
      onServerSelected: _connectToDiscoveredServer,
      onRefreshServers: _refreshDiscoveredServers,
      onSaveConfig: _saveConfig,
      onClearTmdbApiKey: _clearTmdbApiKey,
      onFetchTmdbKeyFromServer: _fetchTmdbKeyFromServer,
      onResetDeviceData: _resetDeviceData,
      onManualSync: _performManualSync,
    );
  }

  Future<void> _setUseHouseholdSources(bool value) async {
    HouseholdSourceMergeResult? mergeResult;
    if (value) {
      mergeResult = await _syncOrchestrator.mergeHouseholdSourcesOnOptIn();
    }

    await LocalDatabase.instance.setSetting(
      key: HomeSnapshotService.useHouseholdSourcesKey,
      value: value ? 'true' : 'false',
    );
    _refreshSnapshot();
    if (!value) {
      _showMessage('Household sources disabled on this device.');
      return;
    }

    final uploaded = mergeResult?.uploaded ?? 0;
    final downloaded = mergeResult?.downloaded ?? 0;
    _showMessage(
      'Household sources enabled. Uploaded $uploaded local source${uploaded == 1 ? '' : 's'} and downloaded $downloaded household source${downloaded == 1 ? '' : 's'}.',
    );
  }

  Future<void> _setSearchForMatchesWhenAddingShows(bool value) async {
    await LocalDatabase.instance.setSetting(
      key: HomeSnapshotService.searchForMatchesWhenAddingShowsKey,
      value: value ? 'true' : 'false',
    );
    _refreshSnapshot();
  }
}
