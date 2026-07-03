import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'src/auth/auth_service.dart';
import 'src/config/client_config.dart';
import 'src/config/config_precedence_service.dart';
import 'src/device/device_identity_service.dart';
import 'src/local/local_database.dart';
import 'src/local/local_models.dart';
import 'src/scheduler/task_error_policy.dart';
import 'src/scheduler/scheduler_service.dart';
import 'src/security/secure_settings_service.dart';
import 'src/settings/device_settings_service.dart';
import 'src/session/session_bootstrap.dart';
import 'src/session/session_models.dart';
import 'src/sync/sync_orchestrator.dart';
import 'src/tmdb/tmdb_models.dart';
import 'src/tmdb/tmdb_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyTvApp());
}

class MyTvApp extends StatelessWidget {
  const MyTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MyTV',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0E8A6A)),
      ),
      home: const _HomeScreen(),
    );
  }
}

class _HomeScreen extends StatefulWidget {
  const _HomeScreen();

  @override
  State<_HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<_HomeScreen> with WidgetsBindingObserver {
  final _serverUrlController = TextEditingController();
  final _tmdbApiKeyController = TextEditingController();
  final _tmdbWatchRegionController = TextEditingController();
  final _uuid = const Uuid();
  late final AuthService _authService;
  late final DeviceIdentityService _deviceIdentityService;
  late final SchedulerService _schedulerService;
  late final SecureSettingsService _secureSettingsService;
  late final DeviceSettingsService _deviceSettingsService;
  late final SyncOrchestrator _syncOrchestrator;
  late final TmdbService _tmdbService;
  SessionBootstrapService? _bootstrapService;
  late Future<_HomeSnapshot> _snapshotFuture;
  late final Future<String> _deviceIdFuture;
  String? _activeProfileId;
  bool _useMdnsDiscovery = true;
  bool _savingConfig = false;
  bool _isResettingDevice = false;
  bool _isSyncing = false;
  bool _evaluatingScheduledTasks = false;
  int _selectedTabIndex = 0;
  int _libraryBucketIndex = 0;
  bool _hasHydratedUiFromSnapshot = false;

  void _hydrateUiFromSnapshot(_HomeSnapshot data) {
    if (_hasHydratedUiFromSnapshot) {
      return;
    }

    _serverUrlController.text = data.config.serverBaseUrl;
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
    _deviceIdentityService = DeviceIdentityService(database: LocalDatabase.instance);
    _schedulerService = SchedulerService(database: LocalDatabase.instance);
    _secureSettingsService = SecureSettingsService();
    _deviceSettingsService = DeviceSettingsService(
      database: LocalDatabase.instance,
      secureSettings: _secureSettingsService,
      authService: _authService,
      schedulerService: _schedulerService,
    );
    _syncOrchestrator = SyncOrchestrator(
      database: LocalDatabase.instance,
      authService: _authService,
      deviceIdProvider: () => _deviceIdFuture,
      profileIdProvider: _getStoredActiveProfileId,
    );
    _tmdbService = TmdbService(
      secureSettings: _secureSettingsService,
    );
    _deviceIdFuture = _deviceIdentityService.getOrCreateDeviceId();
    _snapshotFuture = _initializeAndLoad();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _evaluateScheduledTasks();
    }
  }

  Future<_HomeSnapshot> _initializeAndLoad() async {
    await LocalDatabase.instance.initialize();
    await _authService.initialize();
    await _secureSettingsService.migrateLegacyTmdbApiKeyFromDatabase(LocalDatabase.instance);

    // Bootstrap config with precedence rules (app_settings > env fallback > defaults)
    final configPrecedenceService = ConfigPrecedenceService(
      database: LocalDatabase.instance,
    );
    await configPrecedenceService.bootstrapConfig();

    _bootstrapService = SessionBootstrapService(
      database: LocalDatabase.instance,
      authState: _authService.currentState,
    );

    // Ensure standard scheduler tasks exist
    await _schedulerService.ensureStandardTasks();
    unawaited(_evaluateScheduledTasks());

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

  void _scheduleUiHydration(_HomeSnapshot data) {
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
    await _synchronizeNow();
  }

  void _handleDateRolloverTask() {
    if (mounted) {
      setState(() {
        _snapshotFuture = _loadSnapshot();
      });
    }
  }

  Future<void> _handleTmdbRefreshTask() async {
    if (!await _tmdbService.isConfigured()) {
      return;
    }

    final activeProfileId = await _getStoredActiveProfileId() ?? 'flutter-demo-profile';
    final shows = await LocalDatabase.instance.getShows(profileId: activeProfileId);
    var updatedCount = 0;

    for (final show in shows) {
      final tmdbId = _extractTmdbIdFromShow(show);
      if (tmdbId == null) {
        continue;
      }

      final bundle = await _tmdbService.fetchShowBundle(tmdbId);
      final mergedPayload = _buildShowPayload(
        id: show.id,
        profileId: show.profileId,
        title: _asStringValue(bundle.rawDetails['name']) ?? show.title,
        service: show.service ?? bundle.suggestedService,
        status: show.status,
        isArchived: show.isArchived,
        updatedAt: show.updatedAt,
        existingPayload: _decodeObjectMap(show.rawJson),
        tmdbBundle: bundle,
      );

      await LocalDatabase.instance.upsertShow(
        LocalShow(
          id: show.id,
          profileId: show.profileId,
          title: _asStringValue(mergedPayload['title']) ?? show.title,
          status: _asStringValue(mergedPayload['status']) ?? show.status,
          updatedAt: show.updatedAt,
          service: _asStringValue(mergedPayload['service']),
          isArchived: show.isArchived,
          rawJson: jsonEncode(mergedPayload),
        ),
      );
      updatedCount++;
    }

    if (updatedCount <= 0) {
      return;
    }

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
  }
  
  Future<String?> _getStoredActiveProfileId() async {
    return LocalDatabase.instance.getSetting('session.activeProfileId');
  }

  Map<String, Object?> _decodeObjectMap(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) {
      return <String, Object?>{};
    }

    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map<String, dynamic>) {
        return decoded.cast<String, Object?>();
      }
      if (decoded is Map) {
        return decoded.cast<String, Object?>();
      }
    } catch (_) {
      return <String, Object?>{};
    }

    return <String, Object?>{};
  }

  int? _asIntValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  String? _asStringValue(Object? value) {
    if (value == null) return null;
    final text = value.toString().trim();
    if (text.isEmpty) {
      return null;
    }
    return text;
  }

  Map<String, Object?>? _extractTmdbData(Map<String, Object?> payload) {
    final tmdbData = payload['tmdbData'];
    if (tmdbData is Map<String, dynamic>) {
      return tmdbData.cast<String, Object?>();
    }
    if (tmdbData is Map) {
      return tmdbData.cast<String, Object?>();
    }
    return null;
  }

  int? _extractTmdbIdFromShow(LocalShow show) {
    final payload = _decodeObjectMap(show.rawJson);
    return _asIntValue(payload['tmdbId']) ?? _asIntValue(_extractTmdbData(payload)?['id']);
  }

  int? _estimateEpisodesRemaining(
    Map<String, Object?>? tmdbData,
    int currentSeason,
    int currentEpisode,
  ) {
    if (tmdbData == null) {
      return null;
    }

    final seasonsValue = tmdbData['seasons'];
    if (seasonsValue is! List<dynamic>) {
      return null;
    }

    final now = DateTime.now();
    var aired = 0;
    var watched = 0;

    for (final season in seasonsValue.whereType<Map>()) {
      final seasonMap = season.cast<String, Object?>();
      final seasonNumber = _asIntValue(seasonMap['season_number']) ?? _asIntValue(seasonMap['seasonNumber']);
      if (seasonNumber == null) {
        continue;
      }

      final episodeCount = _asIntValue(seasonMap['episode_count']) ?? _asIntValue(seasonMap['episodeCount']) ?? 0;
      final airDateText = _asStringValue(seasonMap['air_date']) ?? _asStringValue(seasonMap['airDate']);
      final airDate = airDateText == null ? null : DateTime.tryParse(airDateText);
      final hasAired = airDate == null || !airDate.isAfter(now);
      if (!hasAired) {
        continue;
      }

      aired += episodeCount;
      if (seasonNumber < currentSeason) {
        watched += episodeCount;
      } else if (seasonNumber == currentSeason) {
        watched += currentEpisode.clamp(0, episodeCount);
      }
    }

    return (aired - watched).clamp(0, aired);
  }

  Map<String, Object?> _buildShowPayload({
    required String id,
    required String profileId,
    required String title,
    required String? service,
    required String status,
    required bool isArchived,
    required String updatedAt,
    required Map<String, Object?> existingPayload,
    TmdbShowBundle? tmdbBundle,
  }) {
    final payload = <String, Object?>{...existingPayload};
    final tmdbData = tmdbBundle?.rawDetails ?? _extractTmdbData(payload);
    final currentSeason = _asIntValue(payload['currentSeason']) ?? 1;
    final currentEpisode = _asIntValue(payload['currentEpisode']) ?? 0;

    payload['id'] = id;
    payload['profileId'] = profileId;
    payload['title'] = title;
    payload['service'] = service;
    payload['status'] = status;
    payload['isArchived'] = isArchived;
    payload['updatedAt'] = updatedAt;
    payload['currentSeason'] = currentSeason;
    payload['currentEpisode'] = currentEpisode;

    if (tmdbBundle != null) {
      payload['tmdbId'] = tmdbBundle.tmdbId;
      payload['posterUrl'] = tmdbBundle.posterUrl;
      payload['tmdbData'] = tmdbBundle.rawDetails;
      payload['totalSeasons'] = _asIntValue(tmdbBundle.rawDetails['number_of_seasons']);
      payload['totalEpisodes'] = _asIntValue(tmdbBundle.rawDetails['number_of_episodes']);
      payload['nextEpisodeReleaseDate'] = _asStringValue(
        (tmdbBundle.rawDetails['next_episode_to_air'] as Map?)?['air_date'],
      );
      payload['lastAiredDate'] = _asStringValue(
        (tmdbBundle.rawDetails['last_episode_to_air'] as Map?)?['air_date'],
      );
    }

    final remaining = _estimateEpisodesRemaining(tmdbData, currentSeason, currentEpisode);
    if (remaining != null) {
      payload['episodesRemaining'] = remaining;
    }

    return payload;
  }

  Future<void> _synchronizeNow() async {
    await _syncOrchestrator.synchronizeNow();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bootstrapService?.dispose();
    _serverUrlController.dispose();
    _tmdbApiKeyController.dispose();
    _tmdbWatchRegionController.dispose();
    super.dispose();
  }

  Future<_HomeSnapshot> _loadSnapshot() async {
    await LocalDatabase.instance.initialize();
    final session = await _bootstrapService!.bootstrap();
    final effectiveProfileId = session.activeProfileId ?? 'flutter-demo-profile';
    final counts = await LocalDatabase.instance.getCounts(profileId: effectiveProfileId);
    final shows = await LocalDatabase.instance.getShows(profileId: effectiveProfileId);
    final sources = await LocalDatabase.instance.getSources(profileId: effectiveProfileId);
    final recommendations = await LocalDatabase.instance.getRecommendations(profileId: effectiveProfileId);
    final contacts = await LocalDatabase.instance.getContacts(profileId: effectiveProfileId);
    final config = await LocalDatabase.instance.getClientConfig();
    final tmdbApiKey = await _secureSettingsService.readTmdbApiKey() ?? '';
    final tmdbWatchRegion = await LocalDatabase.instance.getSetting('tmdb.watchRegion') ?? 'US';
    _activeProfileId = session.activeProfileId;
    return _HomeSnapshot(
      counts: counts,
      shows: shows,
      sources: sources,
      recommendations: recommendations,
      contacts: contacts,
      config: config,
      tmdbApiKey: tmdbApiKey,
      tmdbWatchRegion: tmdbWatchRegion,
      session: session,
    );
  }

  Future<void> _showCreateShowDialog() async {
    final titleController = TextEditingController();
    final serviceController = TextEditingController();
    final statusController = TextEditingController(text: 'watching');
    var searchResults = <TmdbSearchResult>[];
    TmdbSearchResult? selectedResult;
    var searchError = '';
    var isSearching = false;
    var isSaving = false;

    final created = await showDialog<bool>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> runTmdbSearch() async {
              final query = titleController.text.trim();
              if (query.length < 2) {
                setDialogState(() {
                  searchError = 'Enter at least 2 characters to search TMDB.';
                });
                return;
              }

              setDialogState(() {
                isSearching = true;
                searchError = '';
              });

              try {
                final results = await _tmdbService.searchShows(query);
                setDialogState(() {
                  searchResults = results;
                  selectedResult = null;
                });
              } catch (e) {
                setDialogState(() {
                  searchResults = <TmdbSearchResult>[];
                  searchError = e.toString();
                });
              } finally {
                setDialogState(() {
                  isSearching = false;
                });
              }
            }

            return AlertDialog(
              title: const Text('Add Show'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: titleController,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText: 'Title',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          onPressed: isSearching ? null : runTmdbSearch,
                          icon: isSearching
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.search),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: serviceController,
                      decoration: const InputDecoration(
                        labelText: 'Service (optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: statusController,
                      decoration: const InputDecoration(
                        labelText: 'Status (watching/completed/paused)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (searchError.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        searchError,
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ],
                    if (searchResults.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'TMDB Results',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: searchResults.length,
                          itemBuilder: (context, index) {
                            final result = searchResults[index];
                            final isSelected = selectedResult?.tmdbId == result.tmdbId;
                            return Card(
                              color: isSelected ? Theme.of(context).colorScheme.secondaryContainer : null,
                              child: ListTile(
                                leading: _buildShowPoster(result.posterUrl),
                                title: Text(result.title),
                                subtitle: Text(result.year ?? 'Unknown year'),
                                trailing: isSelected ? const Icon(Icons.check_circle) : null,
                                onTap: () {
                                  setDialogState(() {
                                    selectedResult = result;
                                    titleController.text = result.title;
                                  });
                                },
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.of(context).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final title = titleController.text.trim();
                          final service = serviceController.text.trim();
                          final status = statusController.text.trim();
                          if (title.isEmpty) {
                            return;
                          }

                          setDialogState(() {
                            isSaving = true;
                            searchError = '';
                          });

                          try {
                            TmdbShowBundle? tmdbBundle;
                            var resolvedTitle = title;
                            var resolvedService = service.isEmpty ? null : service;
                            if (selectedResult != null) {
                              tmdbBundle = await _tmdbService.fetchShowBundle(selectedResult!.tmdbId);
                              resolvedTitle = _asStringValue(tmdbBundle.rawDetails['name']) ?? resolvedTitle;
                              resolvedService = tmdbBundle.suggestedService ?? resolvedService;
                            }

                            await _createLocalShow(
                              title: resolvedTitle,
                              service: resolvedService,
                              status: status.isEmpty ? 'watching' : status,
                              tmdbBundle: tmdbBundle,
                            );
                            if (!context.mounted) return;
                            Navigator.of(context).pop(true);
                          } catch (e) {
                            setDialogState(() {
                              searchError = e.toString();
                              isSaving = false;
                            });
                          }
                        },
                  child: Text(isSaving ? 'Saving...' : 'Save'),
                ),
              ],
            );
          },
        );
      },
    );

    titleController.dispose();
    serviceController.dispose();
    statusController.dispose();

    if (created == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Show created locally and queued for sync.')),
      );
    }
  }

  Future<void> _showEditShowDialog(LocalShow show) async {
    final titleController = TextEditingController(text: show.title);
    final serviceController = TextEditingController(text: show.service ?? '');
    final statusController = TextEditingController(text: show.status);

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit Show'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Title',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: serviceController,
                decoration: const InputDecoration(
                  labelText: 'Service (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: statusController,
                decoration: const InputDecoration(
                  labelText: 'Status (watching/completed/paused)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final title = titleController.text.trim();
                final service = serviceController.text.trim();
                final status = statusController.text.trim();
                if (title.isEmpty) {
                  return;
                }
                await _updateLocalShow(
                  show,
                  title: title,
                  service: service.isEmpty ? null : service,
                  status: status.isEmpty ? show.status : status,
                  isArchived: show.isArchived,
                );
                if (!context.mounted) return;
                Navigator.of(context).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    titleController.dispose();
    serviceController.dispose();
    statusController.dispose();

    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Show updated locally and queued for sync.')),
      );
    }
  }

  Future<void> _toggleArchived(LocalShow show) async {
    await _updateLocalShow(
      show,
      title: show.title,
      service: show.service,
      status: show.status,
      isArchived: !show.isArchived,
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          show.isArchived
              ? 'Show restored locally and queued for sync.'
              : 'Show archived locally and queued for sync.',
        ),
      ),
    );
  }

  Future<void> _confirmDeleteShow(LocalShow show) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete Show'),
          content: Text('Delete "${show.title}" locally and queue the delete for sync?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    await _deleteLocalShow(show);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Show deleted locally and queued for sync.')),
    );
  }

  Future<void> _createLocalShow({
    required String title,
    required String? service,
    required String status,
    TmdbShowBundle? tmdbBundle,
  }) async {
    final profileId = await _getStoredActiveProfileId() ?? 'flutter-demo-profile';
    final now = DateTime.now().toUtc().toIso8601String();
    final showId = _uuid.v4();
    final operationId = _uuid.v4();
    final payload = _buildShowPayload(
      id: showId,
      profileId: profileId,
      title: title,
      service: service,
      status: status,
      isArchived: false,
      updatedAt: now,
      existingPayload: const <String, Object?>{},
      tmdbBundle: tmdbBundle,
    );

    await LocalDatabase.instance.upsertShow(
      LocalShow(
        id: showId,
        profileId: profileId,
        title: _asStringValue(payload['title']) ?? title,
        status: _asStringValue(payload['status']) ?? status,
        updatedAt: now,
        service: _asStringValue(payload['service']),
        rawJson: jsonEncode(payload),
      ),
    );

    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: operationId,
        profileId: profileId,
        entityType: 'show',
        entityId: showId,
        action: 'create',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
  }

  Future<void> _updateLocalShow(
    LocalShow show, {
    required String title,
    required String? service,
    required String status,
    required bool isArchived,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final payload = _buildShowPayload(
      id: show.id,
      profileId: show.profileId,
      title: title,
      service: service,
      status: status,
      isArchived: isArchived,
      updatedAt: now,
      existingPayload: _decodeObjectMap(show.rawJson),
    );

    await LocalDatabase.instance.upsertShow(
      LocalShow(
        id: show.id,
        profileId: show.profileId,
        title: _asStringValue(payload['title']) ?? title,
        status: _asStringValue(payload['status']) ?? status,
        updatedAt: now,
        service: _asStringValue(payload['service']),
        isArchived: isArchived,
        rawJson: jsonEncode(payload),
      ),
    );

    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: show.profileId,
        entityType: 'show',
        entityId: show.id,
        action: 'update',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
  }

  Future<void> _deleteLocalShow(LocalShow show) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await LocalDatabase.instance.deleteEntity(table: 'shows', id: show.id);
    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: show.profileId,
        entityType: 'show',
        entityId: show.id,
        action: 'delete',
        payloadJson: jsonEncode({
          'id': show.id,
          'profileId': show.profileId,
          'updatedAt': now,
        }),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
  }

  Future<void> _showCreateSourceDialog() async {
    final nameController = TextEditingController();
    final typeController = TextEditingController(text: 'streaming');
    final networkController = TextEditingController();
    final aliasForSourceController = TextEditingController();
    final providedBySourceController = TextEditingController();
    final suspendedAtController = TextEditingController();

    final created = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Add Source'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: typeController,
                  decoration: const InputDecoration(
                    labelText: 'Type',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: networkController,
                  decoration: const InputDecoration(
                    labelText: 'Network (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: aliasForSourceController,
                  decoration: const InputDecoration(
                    labelText: 'Alias For Source ID (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: providedBySourceController,
                  decoration: const InputDecoration(
                    labelText: 'Provided By Source ID (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: suspendedAtController,
                  decoration: const InputDecoration(
                    labelText: 'Suspended At ISO timestamp (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameController.text.trim();
                final type = typeController.text.trim();
                final network = networkController.text.trim();
                final aliasForSourceId = aliasForSourceController.text.trim();
                final providedBySourceId = providedBySourceController.text.trim();
                final suspendedAt = suspendedAtController.text.trim();
                if (name.isEmpty || type.isEmpty) {
                  return;
                }
                await _createLocalSource(
                  name: name,
                  type: type,
                  networkName: network.isEmpty ? null : network,
                  aliasForSourceId: aliasForSourceId.isEmpty ? null : aliasForSourceId,
                  providedBySourceId: providedBySourceId.isEmpty ? null : providedBySourceId,
                  suspendedAt: suspendedAt.isEmpty ? null : suspendedAt,
                );
                if (!context.mounted) return;
                Navigator.of(context).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    nameController.dispose();
    typeController.dispose();
    networkController.dispose();
    aliasForSourceController.dispose();
    providedBySourceController.dispose();
    suspendedAtController.dispose();

    if (created == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Source created locally and queued for sync.')),
      );
    }
  }

  Future<void> _showEditSourceDialog(LocalSource source) async {
    final nameController = TextEditingController(text: source.name);
    final typeController = TextEditingController(text: source.type);
    final networkController = TextEditingController(text: source.networkName ?? '');
    final aliasForSourceController = TextEditingController(text: source.aliasForSourceId ?? '');
    final providedBySourceController = TextEditingController(text: source.providedBySourceId ?? '');
    final suspendedAtController = TextEditingController(text: source.suspendedAt ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit Source'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: typeController,
                  decoration: const InputDecoration(
                    labelText: 'Type',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: networkController,
                  decoration: const InputDecoration(
                    labelText: 'Network (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: aliasForSourceController,
                  decoration: const InputDecoration(
                    labelText: 'Alias For Source ID (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: providedBySourceController,
                  decoration: const InputDecoration(
                    labelText: 'Provided By Source ID (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: suspendedAtController,
                  decoration: const InputDecoration(
                    labelText: 'Suspended At ISO timestamp (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameController.text.trim();
                final type = typeController.text.trim();
                final network = networkController.text.trim();
                final aliasForSourceId = aliasForSourceController.text.trim();
                final providedBySourceId = providedBySourceController.text.trim();
                final suspendedAt = suspendedAtController.text.trim();
                if (name.isEmpty || type.isEmpty) {
                  return;
                }
                await _updateLocalSource(
                  source,
                  name: name,
                  type: type,
                  networkName: network.isEmpty ? null : network,
                  aliasForSourceId: aliasForSourceId.isEmpty ? null : aliasForSourceId,
                  providedBySourceId: providedBySourceId.isEmpty ? null : providedBySourceId,
                  suspendedAt: suspendedAt.isEmpty ? null : suspendedAt,
                  isActive: source.isActive,
                );
                if (!context.mounted) return;
                Navigator.of(context).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    nameController.dispose();
    typeController.dispose();
    networkController.dispose();
    aliasForSourceController.dispose();
    providedBySourceController.dispose();
    suspendedAtController.dispose();

    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Source updated locally and queued for sync.')),
      );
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
    final profileId = await _getStoredActiveProfileId() ?? 'flutter-demo-profile';
    final now = DateTime.now().toUtc().toIso8601String();
    final sourceId = _uuid.v4();
    final operationId = _uuid.v4();
    final normalizedAliasForSourceId = aliasForSourceId == null || aliasForSourceId.trim().isEmpty
        ? null
        : aliasForSourceId.trim();
    final normalizedProvidedBySourceId = normalizedAliasForSourceId != null
        ? null
        : (providedBySourceId == null || providedBySourceId.trim().isEmpty
            ? null
            : providedBySourceId.trim());
    final normalizedSuspendedAt = suspendedAt == null || suspendedAt.trim().isEmpty
        ? null
        : suspendedAt.trim();
    final payload = <String, Object?>{
      'id': sourceId,
      'profileId': profileId,
      'name': name,
      'type': type,
      'isActive': true,
      'networkName': networkName,
      'aliasForSourceId': normalizedAliasForSourceId,
      'providedBySourceId': normalizedProvidedBySourceId,
      'suspendedAt': normalizedSuspendedAt,
      'updatedAt': now,
    };

    await LocalDatabase.instance.upsertSource(
      LocalSource(
        id: sourceId,
        profileId: profileId,
        name: name,
        type: type,
        isActive: true,
        networkName: networkName,
        aliasForSourceId: normalizedAliasForSourceId,
        providedBySourceId: normalizedProvidedBySourceId,
        suspendedAt: normalizedSuspendedAt,
        updatedAt: now,
        rawJson: jsonEncode(payload),
      ),
    );

    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: operationId,
        profileId: profileId,
        entityType: 'source',
        entityId: sourceId,
        action: 'create',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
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
    final now = DateTime.now().toUtc().toIso8601String();
    final normalizedAliasForSourceId = aliasForSourceId == null || aliasForSourceId.trim().isEmpty
        ? null
        : aliasForSourceId.trim();
    final normalizedProvidedBySourceId = normalizedAliasForSourceId != null
        ? null
        : (providedBySourceId == null || providedBySourceId.trim().isEmpty
            ? null
            : providedBySourceId.trim());
    final normalizedSuspendedAt = suspendedAt == null || suspendedAt.trim().isEmpty
        ? null
        : suspendedAt.trim();
    final payload = <String, Object?>{
      'id': source.id,
      'profileId': source.profileId,
      'name': name,
      'type': type,
      'isActive': isActive,
      'networkName': networkName,
      'aliasForSourceId': normalizedAliasForSourceId,
      'providedBySourceId': normalizedProvidedBySourceId,
      'suspendedAt': normalizedSuspendedAt,
      'updatedAt': now,
    };

    await LocalDatabase.instance.upsertSource(
      LocalSource(
        id: source.id,
        profileId: source.profileId,
        name: name,
        type: type,
        isActive: isActive,
        networkName: networkName,
        aliasForSourceId: normalizedAliasForSourceId,
        providedBySourceId: normalizedProvidedBySourceId,
        suspendedAt: normalizedSuspendedAt,
        updatedAt: now,
        rawJson: jsonEncode(payload),
      ),
    );

    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: source.profileId,
        entityType: 'source',
        entityId: source.id,
        action: 'update',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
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

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          source.isActive
              ? 'Source disabled locally and queued for sync.'
              : 'Source enabled locally and queued for sync.',
        ),
      ),
    );
  }

  Future<void> _confirmDeleteSource(LocalSource source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete Source'),
          content: Text('Delete "${source.name}" locally and queue the delete for sync?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    final now = DateTime.now().toUtc().toIso8601String();
    await LocalDatabase.instance.deleteEntity(table: 'sources', id: source.id);
    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: source.profileId,
        entityType: 'source',
        entityId: source.id,
        action: 'delete',
        payloadJson: jsonEncode({
          'id': source.id,
          'profileId': source.profileId,
          'updatedAt': now,
        }),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Source deleted locally and queued for sync.')),
    );
  }

  Widget _buildSourceSection(List<LocalSource> sources) {
    return Column(
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Local Sources',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            FilledButton.icon(
              onPressed: _showCreateSourceDialog,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (sources.isEmpty)
          const Text('No local sources yet. Add one here to test source syncing and editing.')
        else
          ...sources.map(_buildSourceCard),
      ],
    );
  }

  Widget _buildRecommendationSection(
    List<LocalRecommendation> recommendations,
    List<LocalShow> shows,
  ) {
    return Column(
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Local Recommendations',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            FilledButton.icon(
              onPressed: _showCreateRecommendationDialog,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (recommendations.isEmpty)
          const Text('No local recommendations yet. Add one to test recommendation syncing.')
        else
          ...recommendations.map((recommendation) => _buildRecommendationCard(recommendation, shows)),
      ],
    );
  }

  Widget _buildRecommendationCard(
    LocalRecommendation recommendation,
    List<LocalShow> shows,
  ) {
    final alreadyInLibrary = shows.any(
      (show) => show.title.trim().toLowerCase() == recommendation.title.trim().toLowerCase(),
    );

    return Card(
      child: ListTile(
        title: Text(recommendation.title),
        subtitle: Text(
          [
            if (recommendation.recommender != null && recommendation.recommender!.isNotEmpty)
              'from ${recommendation.recommender!}',
            if (recommendation.service != null && recommendation.service!.isNotEmpty)
              recommendation.service!,
            if (recommendation.notes != null && recommendation.notes!.isNotEmpty)
              recommendation.notes!,
            if (alreadyInLibrary) 'already in library',
          ].join(' • '),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.tonal(
              onPressed: alreadyInLibrary
                  ? null
                  : () {
                      _acceptRecommendation(recommendation);
                    },
              child: Text(alreadyInLibrary ? 'Added' : 'Accept'),
            ),
            const SizedBox(width: 6),
            PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'edit') {
                  _showEditRecommendationDialog(recommendation);
                }
                if (value == 'delete') {
                  _confirmDeleteRecommendation(recommendation);
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem<String>(
                  value: 'edit',
                  child: Text('Edit'),
                ),
                PopupMenuItem<String>(
                  value: 'delete',
                  child: Text('Delete'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContactSection(List<LocalContact> contacts) {
    return Column(
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Local Contacts',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            FilledButton.icon(
              onPressed: _showCreateContactDialog,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (contacts.isEmpty)
          const Text('No local contacts yet. Add one to test contact syncing and sharing setup.')
        else
          ...contacts.map(_buildContactCard),
      ],
    );
  }

  Widget _buildContactCard(LocalContact contact) {
    return Card(
      child: ListTile(
        title: Text(contact.name),
        subtitle: Text(
          [
            if (contact.friendProfileId != null && contact.friendProfileId!.isNotEmpty)
              'profile ${contact.friendProfileId!}',
            if (contact.secret != null && contact.secret!.isNotEmpty) 'has secret',
          ].join(' • '),
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            switch (value) {
              case 'edit':
                _showEditContactDialog(contact);
                break;
              case 'delete':
                _confirmDeleteContact(contact);
                break;
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem<String>(
              value: 'edit',
              child: Text('Edit Name'),
            ),
            PopupMenuItem<String>(
              value: 'delete',
              child: Text('Delete'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceCard(LocalSource source) {
    final subtitle = _buildSourceSubtitle(source);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFE7EEF8),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                source.type.toUpperCase(),
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF4B5D73),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    source.name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: source.isActive ? const Color(0xFFE8F4EC) : const Color(0xFFF2E8E8),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    source.isActive ? 'ACTIVE' : 'INACTIVE',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: source.isActive ? const Color(0xFF2F6F46) : const Color(0xFF7A4A4A),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () {
                    _showEditSourceDialog(source);
                  },
                  child: const Text('Edit'),
                ),
                OutlinedButton(
                  onPressed: () {
                    _toggleSourceActive(source);
                  },
                  child: Text(source.isActive ? 'Disable' : 'Enable'),
                ),
                FilledButton.tonal(
                  onPressed: () {
                    _confirmDeleteSource(source);
                  },
                  child: const Text('Delete'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _buildSourceSubtitle(LocalSource source) {
    return [
      source.type,
      source.isActive ? 'active' : 'inactive',
      if (source.networkName != null && source.networkName!.isNotEmpty) source.networkName!,
      if (source.aliasForSourceId != null && source.aliasForSourceId!.isNotEmpty)
        'alias:${source.aliasForSourceId!}',
      if (source.providedBySourceId != null && source.providedBySourceId!.isNotEmpty)
        'provider:${source.providedBySourceId!}',
      if (source.suspendedAt != null && source.suspendedAt!.isNotEmpty)
        'suspended:${source.suspendedAt!}',
    ].join(' • ');
  }

  Widget _buildShowSection(
    List<LocalShow> shows, {
    String title = 'Local Shows',
    String emptyMessage = 'No local shows yet. Add one here to test local-first editing and sync queueing.',
  }) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            FilledButton.icon(
              onPressed: _showCreateShowDialog,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (shows.isEmpty)
          Text(emptyMessage)
        else
          ...shows.map(_buildShowCard),
      ],
    );
  }

  Widget _buildShowCard(LocalShow show) {
    final statusLabel = show.status.replaceAll('-', ' ');
    final serviceName = show.service?.trim();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (serviceName != null && serviceName.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFE7EEF8),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  serviceName.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF4B5D73),
                  ),
                ),
              ),
            if (serviceName != null && serviceName.isNotEmpty) const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    show.title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: show.isArchived ? const Color(0xFFF2E8E8) : const Color(0xFFE8F4EC),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    show.isArchived ? 'ARCHIVED' : statusLabel.toUpperCase(),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: show.isArchived ? const Color(0xFF7A4A4A) : const Color(0xFF2F6F46),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () {
                    _showEditShowDialog(show);
                  },
                  child: const Text('Edit'),
                ),
                OutlinedButton(
                  onPressed: () {
                    _toggleArchived(show);
                  },
                  child: Text(show.isArchived ? 'Restore' : 'Archive'),
                ),
                FilledButton.tonal(
                  onPressed: () {
                    _confirmDeleteShow(show);
                  },
                  child: const Text('Delete'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateRecommendationDialog() async {
    final titleController = TextEditingController();
    final recommenderController = TextEditingController();
    final serviceController = TextEditingController();
    final notesController = TextEditingController();

    final created = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Add Recommendation'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Title',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: recommenderController,
                  decoration: const InputDecoration(
                    labelText: 'Recommender (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: serviceController,
                  decoration: const InputDecoration(
                    labelText: 'Service (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesController,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Notes (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final title = titleController.text.trim();
                if (title.isEmpty) {
                  return;
                }
                await _createLocalRecommendation(
                  title: title,
                  recommender: recommenderController.text.trim().isEmpty
                      ? null
                      : recommenderController.text.trim(),
                  service: serviceController.text.trim().isEmpty
                      ? null
                      : serviceController.text.trim(),
                  notes: notesController.text.trim().isEmpty
                      ? null
                      : notesController.text.trim(),
                );
                if (!context.mounted) return;
                Navigator.of(context).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    titleController.dispose();
    recommenderController.dispose();
    serviceController.dispose();
    notesController.dispose();

    if (created == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Recommendation created locally and queued for sync.')),
      );
    }
  }

  Future<void> _createLocalRecommendation({
    required String title,
    required String? recommender,
    required String? service,
    required String? notes,
  }) async {
    final profileId = await _getStoredActiveProfileId() ?? 'flutter-demo-profile';
    final now = DateTime.now().toUtc().toIso8601String();
    final recommendationId = _uuid.v4();
    final operationId = _uuid.v4();
    final payload = <String, Object?>{
      'id': recommendationId,
      'profileId': profileId,
      'title': title,
      'recommender': recommender,
      'service': service,
      'notes': notes,
      'updatedAt': now,
    };

    await LocalDatabase.instance.upsertRecommendation(
      LocalRecommendation(
        id: recommendationId,
        profileId: profileId,
        title: title,
        updatedAt: now,
        recommender: recommender,
        service: service,
        notes: notes,
        rawJson: jsonEncode(payload),
      ),
    );

    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: operationId,
        profileId: profileId,
        entityType: 'recommendation',
        entityId: recommendationId,
        action: 'create',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
  }

  Future<void> _confirmDeleteRecommendation(LocalRecommendation recommendation) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete Recommendation'),
          content: Text('Delete "${recommendation.title}" locally and queue the delete for sync?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    final now = DateTime.now().toUtc().toIso8601String();
    await LocalDatabase.instance.deleteEntity(table: 'recommendations', id: recommendation.id);
    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: recommendation.profileId,
        entityType: 'recommendation',
        entityId: recommendation.id,
        action: 'delete',
        payloadJson: jsonEncode({
          'id': recommendation.id,
          'profileId': recommendation.profileId,
          'updatedAt': now,
        }),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Recommendation deleted locally and queued for sync.')),
    );
  }

  Future<void> _acceptRecommendation(LocalRecommendation recommendation) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final showId = _uuid.v4();
    final showPayload = <String, Object?>{
      'id': showId,
      'profileId': recommendation.profileId,
      'title': recommendation.title,
      'service': recommendation.service,
      'status': 'watching',
      'isArchived': false,
      'updatedAt': now,
      'acceptedFromRecommendationId': recommendation.id,
    };

    await LocalDatabase.instance.upsertShow(
      LocalShow(
        id: showId,
        profileId: recommendation.profileId,
        title: recommendation.title,
        status: 'watching',
        updatedAt: now,
        service: recommendation.service,
        rawJson: jsonEncode(showPayload),
      ),
    );

    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: recommendation.profileId,
        entityType: 'show',
        entityId: showId,
        action: 'create',
        payloadJson: jsonEncode(showPayload),
        createdAt: now,
      ),
    );

    await LocalDatabase.instance.deleteEntity(table: 'recommendations', id: recommendation.id);
    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: recommendation.profileId,
        entityType: 'recommendation',
        entityId: recommendation.id,
        action: 'delete',
        payloadJson: jsonEncode({
          'id': recommendation.id,
          'profileId': recommendation.profileId,
          'updatedAt': now,
        }),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
      _selectedTabIndex = 1;
      _libraryBucketIndex = 0;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Accepted "${recommendation.title}" into Library.')),
    );
  }

  Future<void> _showCreateContactDialog() async {
    final nameController = TextEditingController();
    final friendProfileIdController = TextEditingController();
    final secretController = TextEditingController();

    final created = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Add Contact'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: friendProfileIdController,
                  decoration: const InputDecoration(
                    labelText: 'Friend Profile ID (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: secretController,
                  decoration: const InputDecoration(
                    labelText: 'Shared Secret (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameController.text.trim();
                if (name.isEmpty) {
                  return;
                }
                await _createLocalContact(
                  name: name,
                  friendProfileId: friendProfileIdController.text.trim().isEmpty
                      ? null
                      : friendProfileIdController.text.trim(),
                  secret: secretController.text.trim().isEmpty
                      ? null
                      : secretController.text.trim(),
                );
                if (!context.mounted) return;
                Navigator.of(context).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    nameController.dispose();
    friendProfileIdController.dispose();
    secretController.dispose();

    if (created == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Contact created locally and queued for sync.')),
      );
    }
  }

  Future<void> _showEditContactDialog(LocalContact contact) async {
    final nameController = TextEditingController(text: contact.name);
    final friendProfileIdController = TextEditingController(text: contact.friendProfileId ?? '');
    final secretController = TextEditingController(text: contact.secret ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit Contact'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: friendProfileIdController,
                  decoration: const InputDecoration(
                    labelText: 'Friend Profile ID (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: secretController,
                  decoration: const InputDecoration(
                    labelText: 'Shared Secret (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameController.text.trim();
                if (name.isEmpty) {
                  return;
                }
                await _updateLocalContact(
                  contact,
                  name: name,
                  friendProfileId: friendProfileIdController.text.trim().isEmpty
                      ? null
                      : friendProfileIdController.text.trim(),
                  secret: secretController.text.trim().isEmpty
                      ? null
                      : secretController.text.trim(),
                );
                if (!context.mounted) return;
                Navigator.of(context).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    nameController.dispose();
  friendProfileIdController.dispose();
  secretController.dispose();

    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Contact updated locally and queued for sync.')),
      );
    }
  }

  Future<void> _createLocalContact({
    required String name,
    required String? friendProfileId,
    required String? secret,
  }) async {
    final profileId = await _getStoredActiveProfileId() ?? 'flutter-demo-profile';
    final now = DateTime.now().toUtc().toIso8601String();
    final contactId = _uuid.v4();
    final operationId = _uuid.v4();
    final payload = <String, Object?>{
      'id': contactId,
      'profileId': profileId,
      'name': name,
      'friendProfileId': friendProfileId,
      'secret': secret,
      'updatedAt': now,
    };

    await LocalDatabase.instance.upsertContact(
      LocalContact(
        id: contactId,
        profileId: profileId,
        name: name,
        updatedAt: now,
        friendProfileId: friendProfileId,
        secret: secret,
        rawJson: jsonEncode(payload),
      ),
    );

    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: operationId,
        profileId: profileId,
        entityType: 'contact',
        entityId: contactId,
        action: 'create',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
  }

  Future<void> _updateLocalContact(
    LocalContact contact, {
    required String name,
    required String? friendProfileId,
    required String? secret,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final payload = <String, Object?>{
      'id': contact.id,
      'profileId': contact.profileId,
      'name': name,
      'friendProfileId': friendProfileId,
      'secret': secret,
      'updatedAt': now,
    };

    await LocalDatabase.instance.upsertContact(
      LocalContact(
        id: contact.id,
        profileId: contact.profileId,
        name: name,
        updatedAt: now,
        friendProfileId: friendProfileId,
        secret: secret,
        rawJson: jsonEncode(payload),
      ),
    );

    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: contact.profileId,
        entityType: 'contact',
        entityId: contact.id,
        action: 'update',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
  }

  Future<void> _confirmDeleteContact(LocalContact contact) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete Contact'),
          content: Text('Delete "${contact.name}" locally and queue the delete for sync?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    final now = DateTime.now().toUtc().toIso8601String();
    await LocalDatabase.instance.deleteEntity(table: 'contacts', id: contact.id);
    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: contact.profileId,
        entityType: 'contact',
        entityId: contact.id,
        action: 'delete',
        payloadJson: jsonEncode({
          'id': contact.id,
          'profileId': contact.profileId,
          'updatedAt': now,
        }),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Contact deleted locally and queued for sync.')),
    );
  }

  Future<void> _showEditRecommendationDialog(LocalRecommendation recommendation) async {
    final titleController = TextEditingController(text: recommendation.title);
    final recommenderController = TextEditingController(text: recommendation.recommender ?? '');
    final serviceController = TextEditingController(text: recommendation.service ?? '');
    final notesController = TextEditingController(text: recommendation.notes ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit Recommendation'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Title',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: recommenderController,
                  decoration: const InputDecoration(
                    labelText: 'Recommender (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: serviceController,
                  decoration: const InputDecoration(
                    labelText: 'Service (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesController,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Notes (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final title = titleController.text.trim();
                if (title.isEmpty) {
                  return;
                }
                await _updateLocalRecommendation(
                  recommendation,
                  title: title,
                  recommender: recommenderController.text.trim().isEmpty
                      ? null
                      : recommenderController.text.trim(),
                  service: serviceController.text.trim().isEmpty
                      ? null
                      : serviceController.text.trim(),
                  notes: notesController.text.trim().isEmpty
                      ? null
                      : notesController.text.trim(),
                );
                if (!context.mounted) return;
                Navigator.of(context).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    titleController.dispose();
    recommenderController.dispose();
    serviceController.dispose();
    notesController.dispose();

    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Recommendation updated locally and queued for sync.')),
      );
    }
  }

  Future<void> _updateLocalRecommendation(
    LocalRecommendation recommendation, {
    required String title,
    required String? recommender,
    required String? service,
    required String? notes,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final payload = <String, Object?>{
      'id': recommendation.id,
      'profileId': recommendation.profileId,
      'title': title,
      'recommender': recommender,
      'service': service,
      'notes': notes,
      'updatedAt': now,
    };

    await LocalDatabase.instance.upsertRecommendation(
      LocalRecommendation(
        id: recommendation.id,
        profileId: recommendation.profileId,
        title: title,
        updatedAt: now,
        recommender: recommender,
        service: service,
        notes: notes,
        rawJson: jsonEncode(payload),
      ),
    );

    await LocalDatabase.instance.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: recommendation.profileId,
        entityType: 'recommendation',
        entityId: recommendation.id,
        action: 'update',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
  }

  Future<void> _saveConfig() async {
    final rawUrl = _serverUrlController.text.trim();
    final tmdbApiKey = _tmdbApiKeyController.text.trim();
    final tmdbWatchRegion = _tmdbWatchRegionController.text.trim().toUpperCase();

    setState(() {
      _savingConfig = true;
    });

    try {
      await _deviceSettingsService.saveDeviceSettings(
        serverBaseUrl: rawUrl,
        useMdnsDiscovery: _useMdnsDiscovery,
        tmdbApiKey: tmdbApiKey,
        tmdbWatchRegion: tmdbWatchRegion,
      );
      if (!mounted) return;
      setState(() {
        _snapshotFuture = _loadSnapshot();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Device settings saved locally.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _savingConfig = false;
        });
      }
    }
  }

  Future<void> _clearTmdbApiKey() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Remove TMDB API Key'),
          content: const Text(
            'Remove the stored TMDB API key from this device? TMDB search and refresh will stop until you add a new key.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    await _deviceSettingsService.clearTmdbApiKey();

    if (!mounted) return;
    _tmdbApiKeyController.clear();
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('TMDB API key removed from this device.')),
    );
  }

  Future<void> _resetDeviceData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Reset Device Data'),
          content: const Text(
            'This clears local shows, sources, recommendations, contacts, queued sync operations, profiles, auth/session state, and TMDB key from this device. Continue?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Reset Device'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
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
      );

      _serverUrlController.clear();
      _tmdbApiKeyController.clear();
      _tmdbWatchRegionController.clear();
      _activeProfileId = null;
      _useMdnsDiscovery = ClientAppConfig.defaults.useMdnsDiscovery;
      _selectedTabIndex = 0;
      _libraryBucketIndex = 0;
      _hasHydratedUiFromSnapshot = false;

      if (!mounted) return;
      setState(() {
        _snapshotFuture = _loadSnapshot();
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Device data reset complete.')),
      );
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
    await _bootstrapService!.setActiveProfileId(profileId);
    if (!mounted) return;
    setState(() {
      _activeProfileId = profileId;
      _snapshotFuture = _loadSnapshot();
    });
  }

  Future<void> _showCreateLocalProfileDialog(SessionBootstrapResult session) async {
    final nameController = TextEditingController();

    final created = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Create Local Profile'),
          content: TextField(
            controller: nameController,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Profile name',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameController.text.trim();
                if (name.isEmpty) {
                  return;
                }

                final newProfile = await _bootstrapService!.createLocalProfile(name: name);
                await _bootstrapService!.setActiveProfileId(newProfile.id);

                if (!context.mounted) return;
                Navigator.of(context).pop(true);
              },
              child: const Text('Create'),
            ),
          ],
        );
      },
    );

    nameController.dispose();

    if (created != true || !mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Local profile created.')),
    );
  }

  Future<void> _showRenameLocalProfileDialog(SessionBootstrapResult session) async {
    final activeProfile = session.profiles.where((profile) => profile.id == _activeProfileId).firstOrNull;
    if (activeProfile == null) {
      return;
    }

    final nameController = TextEditingController(text: activeProfile.name);
    final renamed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Rename Local Profile'),
          content: TextField(
            controller: nameController,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Profile name',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameController.text.trim();
                if (name.isEmpty) {
                  return;
                }

                await _bootstrapService!.renameLocalProfile(
                  profileId: activeProfile.id,
                  name: name,
                );

                if (!context.mounted) return;
                Navigator.of(context).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    nameController.dispose();

    if (renamed != true || !mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Local profile renamed.')),
    );
  }

  Future<void> _confirmDeleteLocalProfile(SessionBootstrapResult session) async {
    final activeProfile = session.profiles.where((profile) => profile.id == _activeProfileId).firstOrNull;
    if (activeProfile == null) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete Local Profile'),
          content: Text('Delete "${activeProfile.name}" from this device?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    final deleted = await _bootstrapService!.deleteLocalProfile(activeProfile.id);

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          deleted
              ? 'Local profile deleted.'
              : 'At least one local profile must remain.',
        ),
      ),
    );
  }

  Future<void> _performManualSync() async {
    if (_isSyncing) return;
    setState(() {
      _isSyncing = true;
    });
    try {
      await _synchronizeNow();
      if (mounted) {
        setState(() {
          _snapshotFuture = _loadSnapshot();
        });
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sync completed successfully.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Sync failed: $e')),
        );
      }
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
    const tabTitles = <String>[
      'Watch Now',
      'Library',
      'Recs',
      'Settings',
    ];

    return Scaffold(
      appBar: AppBar(title: Text(tabTitles[_selectedTabIndex])),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: FutureBuilder<_HomeSnapshot>(
          future: _snapshotFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Text('Startup initialization failed: ${snapshot.error}');
            }

            final data = snapshot.data!;
            _scheduleUiHydration(data);

            switch (_selectedTabIndex) {
              case 0:
                return _buildWatchNowTab(data);
              case 1:
                return _buildLibraryTab(data);
              case 2:
                return _buildRecsTab(data);
              case 3:
                return _buildSettingsTab(data);
              default:
                return _buildWatchNowTab(data);
            }
          },
        ),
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
  }

  Widget _buildWatchNowTab(_HomeSnapshot data) {
    final newReleases = data.shows.where((show) {
      final presentation = _buildShowPresentation(show);
      final hasRemainingContent = (presentation.episodesRemaining ?? 0) > 0;
      final isAvailableNow = !show.isArchived &&
          show.status.toLowerCase() == 'watching' &&
          !_isShowSuspended(show, data.sources);
      return hasRemainingContent && !isAvailableNow;
    }).toList();

    final activeShows = data.shows
        .where((show) => !show.isArchived)
        .where((show) => show.status.toLowerCase() == 'watching')
        .where((show) => !_isShowSuspended(show, data.sources))
        .toList();

    return ListView(
      children: [
        const Text(
          'Find something to watch now',
          style: TextStyle(color: Colors.black54),
        ),
        const SizedBox(height: 16),
        if (newReleases.isNotEmpty) ...[
          Row(
            children: [
              Text(
                'NEW RELEASES',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                      color: Colors.black54,
                    ),
              ),
              const Spacer(),
              Text(
                '${newReleases.length}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: Colors.black45,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...newReleases.map((show) => _buildNewReleaseCard(show, data.sources)),
          const SizedBox(height: 20),
        ],
        Row(
          children: [
            Text(
              'AVAILABLE NOW',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    color: Colors.black54,
                  ),
            ),
            const Spacer(),
            FilledButton.icon(
              onPressed: _showCreateShowDialog,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (activeShows.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No active shows yet. Add one from Home or Library.'),
            ),
          )
        else
          ...activeShows.map((show) => _buildWatchNowCard(show, data.sources)),
      ],
    );
  }

  Widget _buildNewReleaseCard(LocalShow show, List<LocalSource> sources) {
    final presentation = _buildShowPresentation(show);
    final isSuspended = _isShowSuspended(show, sources);
    final isArchived = show.isArchived;
    final serviceName = show.service?.trim() ?? '';

    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        leading: _buildShowPoster(presentation.posterUrl),
        title: Text(show.title),
        subtitle: Text(
          [
            if (presentation.remainingLabel != null) presentation.remainingLabel!,
            if (serviceName.isNotEmpty) serviceName.toUpperCase(),
            if (isSuspended) 'source suspended',
            if (isArchived) 'archived',
          ].join(' • '),
        ),
        trailing: FilledButton.tonal(
          onPressed: isSuspended
              ? null
              : () {
                  _startWatchingNewRelease(show);
                },
          child: const Text('Start Watching'),
        ),
      ),
    );
  }

  Future<void> _startWatchingNewRelease(LocalShow show) async {
    await _updateLocalShow(
      show,
      title: show.title,
      service: show.service,
      status: 'watching',
      isArchived: false,
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Moved "${show.title}" into Watch Now.')),
    );
  }

  Widget _buildWatchNowCard(LocalShow show, List<LocalSource> sources) {
    final presentation = _buildShowPresentation(show);
    final serviceName = show.service?.trim() ?? '';
    final matchingSource = serviceName.isEmpty
        ? null
        : sources.where((source) => source.name.toLowerCase() == serviceName.toLowerCase()).firstOrNull;
    final sourceIsInactive = matchingSource != null && !matchingSource.isActive;
    final isCompleted = show.status.toLowerCase() == 'completed';

    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        leading: _buildShowPoster(presentation.posterUrl),
        title: Text(show.title),
        subtitle: Text(
          [
            if (presentation.upNextLabel != null) presentation.upNextLabel!,
            if (presentation.seasonsLabel != null) presentation.seasonsLabel!,
            if (presentation.remainingLabel != null) presentation.remainingLabel!,
            if (serviceName.isNotEmpty) serviceName.toUpperCase(),
            if (presentation.upNextLabel == null) show.status,
            if (sourceIsInactive) 'source inactive',
          ].join(' • '),
        ),
        trailing: FilledButton.tonalIcon(
          onPressed: isCompleted
              ? null
              : () {
                  _markShowWatched(show);
                },
          icon: Icon(isCompleted ? Icons.check_circle : Icons.check_circle_outline),
          label: Text(isCompleted ? 'Completed' : 'Watched'),
        ),
      ),
    );
  }

  Future<void> _markShowWatched(LocalShow show) async {
    await _updateLocalShow(
      show,
      title: show.title,
      service: show.service,
      status: 'completed',
      isArchived: show.isArchived,
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Marked "${show.title}" as completed locally.')),
    );
  }

  Widget _buildShowPoster(String? posterUrl) {
    if (posterUrl == null || posterUrl.isEmpty) {
      return const CircleAvatar(
        child: Icon(Icons.movie_outlined),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        posterUrl,
        width: 46,
        height: 64,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) {
          return const SizedBox(
            width: 46,
            height: 64,
            child: ColoredBox(
              color: Color(0xFFDCE7E3),
              child: Icon(Icons.broken_image_outlined),
            ),
          );
        },
      ),
    );
  }

  _ShowPresentation _buildShowPresentation(LocalShow show) {
    final raw = _decodeObjectMap(show.rawJson);
    final tmdbData = _extractTmdbData(raw);

    final currentSeason = _asIntValue(raw['currentSeason']) ??
        _asIntValue(raw['season']) ??
        _asIntValue(raw['seasonNumber']);
    final currentEpisode = _asIntValue(raw['currentEpisode']) ??
        _asIntValue(raw['episode']) ??
        _asIntValue(raw['episodeNumber']);
    final totalSeasons = _asIntValue(raw['totalSeasons']) ??
        _asIntValue(raw['seasons']) ??
        _asIntValue(tmdbData?['number_of_seasons']);
    final episodesRemaining = _asIntValue(raw['episodesRemaining']) ??
        _asIntValue(raw['remainingEpisodes']) ??
        _estimateEpisodesRemaining(tmdbData, currentSeason ?? 1, currentEpisode ?? 0);

    final upNextLabel = currentSeason != null && currentEpisode != null
        ? 'Up Next: S$currentSeason E$currentEpisode'
        : null;
    final seasonsLabel = totalSeasons != null ? '$totalSeasons season${totalSeasons == 1 ? '' : 's'}' : null;
    final remainingLabel = episodesRemaining != null
        ? '$episodesRemaining episode${episodesRemaining == 1 ? '' : 's'} remaining'
        : null;

    final posterUrl = _asStringValue(raw['posterUrl']) ??
      _asStringValue(raw['poster']) ??
      _asStringValue(raw['poster_path']) ??
      _asStringValue(raw['image']) ??
      _asStringValue(raw['imageUrl']) ??
      _tmdbService.posterUrlForPath(_asStringValue(tmdbData?['poster_path']));

    return _ShowPresentation(
      upNextLabel: upNextLabel,
      seasonsLabel: seasonsLabel,
      remainingLabel: remainingLabel,
      posterUrl: posterUrl,
      episodesRemaining: episodesRemaining,
    );
  }

  bool _isShowSuspended(LocalShow show, List<LocalSource> sources) {
    final serviceName = show.service?.trim();
    if (serviceName == null || serviceName.isEmpty) {
      return false;
    }

    final matchingSource = sources
        .where((source) => source.name.toLowerCase() == serviceName.toLowerCase())
        .firstOrNull;
    return matchingSource != null && !matchingSource.isActive;
  }

  Widget _buildLibraryTab(_HomeSnapshot data) {
    final activeShows = data.shows
        .where((show) => !show.isArchived)
        .where((show) => !_isShowSuspended(show, data.sources))
        .toList();
    final suspendedShows = data.shows
        .where((show) => !show.isArchived)
        .where((show) => _isShowSuspended(show, data.sources))
        .toList();
    final archivedShows = data.shows.where((show) => show.isArchived).toList();

    final bucketLabels = <String>[
      'Active (${activeShows.length})',
      'Suspended (${suspendedShows.length})',
      'Archived (${archivedShows.length})',
    ];

    final visibleShows = _libraryBucketIndex == 0
        ? activeShows
        : (_libraryBucketIndex == 1 ? suspendedShows : archivedShows);

    return ListView(
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: List.generate(bucketLabels.length, (index) {
            return ChoiceChip(
              label: Text(bucketLabels[index]),
              selected: _libraryBucketIndex == index,
              onSelected: (selected) {
                if (!selected) return;
                setState(() {
                  _libraryBucketIndex = index;
                });
              },
            );
          }),
        ),
        const SizedBox(height: 12),
        _buildShowSection(
          visibleShows,
          title: _libraryBucketIndex == 0
              ? 'Active Shows'
              : (_libraryBucketIndex == 1 ? 'Suspended Shows' : 'Archived Shows'),
          emptyMessage: _libraryBucketIndex == 0
              ? 'No active shows yet. Add one to start your library.'
              : (_libraryBucketIndex == 1
                  ? 'No suspended shows right now.'
                  : 'No archived shows right now.'),
        ),
        const SizedBox(height: 24),
        _buildSourceSection(data.sources),
      ],
    );
  }

  Widget _buildRecsTab(_HomeSnapshot data) {
    return ListView(
      children: [
        _buildRecommendationSection(data.recommendations, data.shows),
        const SizedBox(height: 24),
        _buildContactSection(data.contacts),
      ],
    );
  }

  Widget _buildSettingsTab(_HomeSnapshot data) {
    final counts = data.counts;
    final session = data.session;
    final usingLocalProfiles = session.instanceId.isEmpty;

    return ListView(
      children: [
        const Text(
          'SQLite local-first layer is initialized for shows/sources/recommendations/contacts.',
        ),
        const SizedBox(height: 16),
        Text('Shows: ${counts.shows}'),
        Text('Sources: ${counts.sources}'),
        Text('Recommendations: ${counts.recommendations}'),
        Text('Contacts: ${counts.contacts}'),
        Text('Queued Operations: ${counts.queuedOperations}'),
        const SizedBox(height: 24),
        const Text(
          'Session Bootstrap',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text('Auth required: ${session.authorizationRequired ? 'yes' : 'no'}'),
        Text('Account: ${session.accountId}'),
        if (session.instanceId.isNotEmpty) Text('Server instance: ${session.instanceId}'),
        if (session.mdnsName != null && session.mdnsName!.isNotEmpty)
          Text('mDNS name: ${session.mdnsName}'),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _activeProfileId,
                decoration: const InputDecoration(
                  labelText: 'Active Profile',
                  border: OutlineInputBorder(),
                ),
                items: session.profiles
                    .map(
                      (profile) => DropdownMenuItem<String>(
                        value: profile.id,
                        child: Text(profile.name),
                      ),
                    )
                    .toList(),
                onChanged: _onActiveProfileChanged,
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              onPressed: usingLocalProfiles
                  ? () {
                      _showCreateLocalProfileDialog(session);
                    }
                  : null,
              icon: const Icon(Icons.person_add_alt_1),
              tooltip: usingLocalProfiles
                  ? 'Create local profile'
                  : 'Profile creation is managed by server settings',
            ),
            const SizedBox(width: 8),
            PopupMenuButton<String>(
              enabled: usingLocalProfiles,
              onSelected: (value) {
                if (value == 'rename') {
                  _showRenameLocalProfileDialog(session);
                }
                if (value == 'delete') {
                  _confirmDeleteLocalProfile(session);
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem<String>(
                  value: 'rename',
                  child: Text('Rename profile'),
                ),
                PopupMenuItem<String>(
                  value: 'delete',
                  child: Text('Delete profile'),
                ),
              ],
            ),
          ],
        ),
        if (usingLocalProfiles)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Offline mode: profiles are stored on this device.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Server mode: profile list comes from household server settings.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 24),
        const Text(
          'Client Configuration',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          'Device settings are the primary runtime source. .env is only a development fallback.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _serverUrlController,
          decoration: const InputDecoration(
            labelText: 'Server Base URL',
            hintText: 'http://mytv.local:3000',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Use mDNS discovery'),
          value: _useMdnsDiscovery,
          onChanged: (value) {
            setState(() {
              _useMdnsDiscovery = value;
            });
          },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tmdbApiKeyController,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'TMDB API Key (optional)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _tmdbWatchRegionController,
          decoration: const InputDecoration(
            labelText: 'TMDB Watch Region',
            hintText: 'US',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: _savingConfig ? null : _saveConfig,
          child: Text(_savingConfig ? 'Saving...' : 'Save Device Settings'),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: _savingConfig ? null : _clearTmdbApiKey,
          icon: const Icon(Icons.delete_outline),
          label: const Text('Remove Stored TMDB Key'),
        ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: (_savingConfig || _isResettingDevice) ? null : _resetDeviceData,
          icon: const Icon(Icons.restart_alt),
          label: Text(_isResettingDevice ? 'Resetting...' : 'Reset Device Data'),
        ),
        const SizedBox(height: 24),
        const Text(
          'Sync',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text(
          'Scheduled tasks (sync, date-rollover, TMDB refresh) run automatically when the app is opened.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: _isSyncing ? null : _performManualSync,
          child: Text(_isSyncing ? 'Syncing...' : 'Manual Sync'),
        ),
      ],
    );
  }
}

class _HomeSnapshot {
  const _HomeSnapshot({
    required this.counts,
    required this.shows,
    required this.sources,
    required this.recommendations,
    required this.contacts,
    required this.config,
    required this.tmdbApiKey,
    required this.tmdbWatchRegion,
    required this.session,
  });

  final LocalEntityCounts counts;
  final List<LocalShow> shows;
  final List<LocalSource> sources;
  final List<LocalRecommendation> recommendations;
  final List<LocalContact> contacts;
  final ClientAppConfig config;
  final String tmdbApiKey;
  final String tmdbWatchRegion;
  final SessionBootstrapResult session;
}

class _ShowPresentation {
  const _ShowPresentation({
    required this.upNextLabel,
    required this.seasonsLabel,
    required this.remainingLabel,
    required this.posterUrl,
    required this.episodesRemaining,
  });

  final String? upNextLabel;
  final String? seasonsLabel;
  final String? remainingLabel;
  final String? posterUrl;
  final int? episodesRemaining;
}
