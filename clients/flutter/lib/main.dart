import 'dart:async';

import 'package:flutter/material.dart';

import 'src/auth/auth_service.dart';
import 'src/config/client_config.dart';
import 'src/config/config_precedence_service.dart';
import 'src/contacts/contact_mutation_service.dart';
import 'src/device/device_identity_service.dart';
import 'src/home/home_snapshot.dart';
import 'src/home/home_snapshot_service.dart';
import 'src/home/recs_tab_content.dart';
import 'src/local/local_database.dart';
import 'src/local/local_models.dart';
import 'src/recommendations/recommendation_mutation_service.dart';
import 'src/scheduler/task_error_policy.dart';
import 'src/scheduler/scheduler_service.dart';
import 'src/security/secure_settings_service.dart';
import 'src/shows/show_mutation_service.dart';
import 'src/shows/show_payload_helper.dart';
import 'src/sources/source_helper.dart';
import 'src/sources/source_mutation_service.dart';
import 'src/settings/device_settings_service.dart';
import 'src/settings/settings_tab.dart';
import 'src/session/session_bootstrap.dart';
import 'src/session/session_models.dart';
import 'src/session/session_profile_service.dart';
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
  late final AuthService _authService;
  late final DeviceIdentityService _deviceIdentityService;
  late final SchedulerService _schedulerService;
  late final SecureSettingsService _secureSettingsService;
  late final DeviceSettingsService _deviceSettingsService;
  late final ShowMutationService _showMutationService;
  late final RecommendationMutationService _recommendationMutationService;
  late final ContactMutationService _contactMutationService;
  late final SourceMutationService _sourceMutationService;
  late final SessionProfileService _sessionProfileService;
  late final SyncOrchestrator _syncOrchestrator;
  late final TmdbService _tmdbService;
  HomeSnapshotService? _homeSnapshotService;
  SessionBootstrapService? _bootstrapService;
  late Future<HomeSnapshot> _snapshotFuture;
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

  void _hydrateUiFromSnapshot(HomeSnapshot data) {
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
    _deviceIdentityService = DeviceIdentityService(
      database: LocalDatabase.instance,
    );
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
    );
    await configPrecedenceService.bootstrapConfig();

    _bootstrapService = SessionBootstrapService(
      database: LocalDatabase.instance,
      authState: _authService.currentState,
    );
    _homeSnapshotService = HomeSnapshotService(
      database: LocalDatabase.instance,
      bootstrapService: _bootstrapService!,
      secureSettingsService: _secureSettingsService,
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
    await _synchronizeNow();
  }

  void _handleDateRolloverTask() {
    _refreshSnapshot();
  }

  Future<void> _handleTmdbRefreshTask() async {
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

            return Dialog(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Add Show', style: Theme.of(context).textTheme.titleLarge),
                      const SizedBox(height: 12),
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
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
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
                        const Text(
                          'TMDB Results',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 220,
                          child: ListView.builder(
                            itemCount: searchResults.length,
                            itemBuilder: (context, index) {
                              final result = searchResults[index];
                              final isSelected =
                                  selectedResult?.tmdbId == result.tmdbId;
                              return Card(
                                color: isSelected
                                    ? Theme.of(
                                        context,
                                      ).colorScheme.secondaryContainer
                                    : null,
                                child: ListTile(
                                  leading: _buildShowPoster(result.posterUrl),
                                  title: Text(result.title),
                                  subtitle: Text(result.year ?? 'Unknown year'),
                                  trailing: isSelected
                                      ? const Icon(Icons.check_circle)
                                      : null,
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
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: isSaving
                                ? null
                                : () => Navigator.of(context).pop(false),
                            child: const Text('Cancel'),
                          ),
                          const SizedBox(width: 8),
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
                                      var resolvedService = service.isEmpty
                                          ? null
                                          : service;
                                      if (selectedResult != null) {
                                        tmdbBundle = await _tmdbService
                                            .fetchShowBundle(
                                              selectedResult!.tmdbId,
                                            );
                                        resolvedTitle =
                                            ShowPayloadHelper.asStringValue(
                                              tmdbBundle.rawDetails['name'],
                                            ) ??
                                            resolvedTitle;
                                        resolvedService =
                                            tmdbBundle.suggestedService ??
                                            resolvedService;
                                      }

                                      await _createLocalShow(
                                        title: resolvedTitle,
                                        service: resolvedService,
                                        status: status.isEmpty
                                            ? 'watching'
                                            : status,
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
                      ),
                    ],
                  ),
                ),
              ),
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
        const SnackBar(
          content: Text('Show created locally and queued for sync.'),
        ),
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
      _showMessage('Show updated locally and queued for sync.');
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

    _showMessage(
      show.isArchived
          ? 'Show restored locally and queued for sync.'
          : 'Show archived locally and queued for sync.',
    );
  }

  Future<void> _confirmDeleteShow(LocalShow show) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete Show'),
          content: Text(
            'Delete "${show.title}" locally and queue the delete for sync?',
          ),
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
  }

  Future<void> _updateLocalShow(
    LocalShow show, {
    required String title,
    required String? service,
    required String status,
    required bool isArchived,
  }) async {
    await _showMutationService.updateShow(
      show,
      title: title,
      service: service,
      status: status,
      isArchived: isArchived,
    );

    _refreshSnapshot();
  }

  Future<void> _deleteLocalShow(LocalShow show) async {
    await _showMutationService.deleteShow(show);

    _refreshSnapshot();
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
                final providedBySourceId = providedBySourceController.text
                    .trim();
                final suspendedAt = suspendedAtController.text.trim();
                if (name.isEmpty || type.isEmpty) {
                  return;
                }
                await _createLocalSource(
                  name: name,
                  type: type,
                  networkName: network.isEmpty ? null : network,
                  aliasForSourceId: aliasForSourceId.isEmpty
                      ? null
                      : aliasForSourceId,
                  providedBySourceId: providedBySourceId.isEmpty
                      ? null
                      : providedBySourceId,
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
      _showMessage('Source created locally and queued for sync.');
    }
  }

  Future<void> _showEditSourceDialog(LocalSource source) async {
    final nameController = TextEditingController(text: source.name);
    final typeController = TextEditingController(text: source.type);
    final networkController = TextEditingController(
      text: source.networkName ?? '',
    );
    final aliasForSourceController = TextEditingController(
      text: source.aliasForSourceId ?? '',
    );
    final providedBySourceController = TextEditingController(
      text: source.providedBySourceId ?? '',
    );
    final suspendedAtController = TextEditingController(
      text: source.suspendedAt ?? '',
    );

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
                final providedBySourceId = providedBySourceController.text
                    .trim();
                final suspendedAt = suspendedAtController.text.trim();
                if (name.isEmpty || type.isEmpty) {
                  return;
                }
                await _updateLocalSource(
                  source,
                  name: name,
                  type: type,
                  networkName: network.isEmpty ? null : network,
                  aliasForSourceId: aliasForSourceId.isEmpty
                      ? null
                      : aliasForSourceId,
                  providedBySourceId: providedBySourceId.isEmpty
                      ? null
                      : providedBySourceId,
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete Source'),
          content: Text(
            'Delete "${source.name}" locally and queue the delete for sync?',
          ),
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
    await _sourceMutationService.deleteSource(source);

    _refreshSnapshot();
    _showMessage('Source deleted locally and queued for sync.');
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
          const Text(
            'No local sources yet. Add one here to test source syncing and editing.',
          )
        else
          ...sources.map(_buildSourceCard),
      ],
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: source.isActive
                        ? const Color(0xFFE8F4EC)
                        : const Color(0xFFF2E8E8),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    source.isActive ? 'ACTIVE' : 'INACTIVE',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: source.isActive
                          ? const Color(0xFF2F6F46)
                          : const Color(0xFF7A4A4A),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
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
    return SourceHelper.buildSubtitle(source);
  }

  Widget _buildShowSection(
    List<LocalShow> shows, {
    String title = 'Local Shows',
    String emptyMessage =
        'No local shows yet. Add one here to test local-first editing and sync queueing.',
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
        if (shows.isEmpty) Text(emptyMessage) else ...shows.map(_buildShowCard),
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
            if (serviceName != null && serviceName.isNotEmpty)
              const SizedBox(height: 8),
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: show.isArchived
                        ? const Color(0xFFF2E8E8)
                        : const Color(0xFFE8F4EC),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    show.isArchived ? 'ARCHIVED' : statusLabel.toUpperCase(),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: show.isArchived
                          ? const Color(0xFF7A4A4A)
                          : const Color(0xFF2F6F46),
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
  }

  Future<void> _confirmDeleteRecommendation(
    LocalRecommendation recommendation,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete Recommendation'),
          content: Text(
            'Delete "${recommendation.title}" locally and queue the delete for sync?',
          ),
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
    await _recommendationMutationService.deleteRecommendation(recommendation);

    _refreshSnapshot();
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
    _showMessage('Accepted "${recommendation.title}" into Library.');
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
      _showMessage('Contact created locally and queued for sync.');
    }
  }

  Future<void> _showEditContactDialog(LocalContact contact) async {
    final nameController = TextEditingController(text: contact.name);
    final friendProfileIdController = TextEditingController(
      text: contact.friendProfileId ?? '',
    );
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
  }

  Future<void> _confirmDeleteContact(LocalContact contact) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete Contact'),
          content: Text(
            'Delete "${contact.name}" locally and queue the delete for sync?',
          ),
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
    await _contactMutationService.deleteContact(contact);

    _refreshSnapshot();
    _showMessage('Contact deleted locally and queued for sync.');
  }

  Future<void> _showEditRecommendationDialog(
    LocalRecommendation recommendation,
  ) async {
    final titleController = TextEditingController(text: recommendation.title);
    final recommenderController = TextEditingController(
      text: recommendation.recommender ?? '',
    );
    final serviceController = TextEditingController(
      text: recommendation.service ?? '',
    );
    final notesController = TextEditingController(
      text: recommendation.notes ?? '',
    );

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
  }

  Future<void> _saveConfig() async {
    final rawUrl = _serverUrlController.text.trim();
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

    _tmdbApiKeyController.clear();
    _refreshSnapshot();
    _showMessage('TMDB API key removed from this device.');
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

      _refreshSnapshot();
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
    await _sessionProfileService.setActiveProfileId(profileId);
    _refreshSnapshot(
      updateState: () {
        _activeProfileId = profileId;
      },
    );
  }

  Future<void> _showCreateLocalProfileDialog() async {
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

                await _sessionProfileService.createLocalProfile(name: name);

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

    if (created != true) return;
    _refreshSnapshot();
    _showMessage('Local profile created.');
  }

  Future<void> _showRenameLocalProfileDialog(
    SessionBootstrapResult session,
  ) async {
    final activeProfile = _sessionProfileService.activeProfileFor(
      session,
      _activeProfileId,
    );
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

                await _sessionProfileService.renameLocalProfile(
                  activeProfile,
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

    if (renamed != true) return;
    _refreshSnapshot();
    _showMessage('Local profile renamed.');
  }

  Future<void> _confirmDeleteLocalProfile(
    SessionBootstrapResult session,
  ) async {
    final activeProfile = _sessionProfileService.activeProfileFor(
      session,
      _activeProfileId,
    );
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

    return Scaffold(
      appBar: AppBar(title: Text(tabTitles[_selectedTabIndex])),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: FutureBuilder<HomeSnapshot>(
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

  Widget _buildWatchNowTab(HomeSnapshot data) {
    final newReleases = data.shows.where((show) {
      final presentation = _buildShowPresentation(show);
      final hasRemainingContent = (presentation.episodesRemaining ?? 0) > 0;
      final isAvailableNow =
          !show.isArchived &&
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
          ...newReleases.map(
            (show) => _buildNewReleaseCard(show, data.sources),
          ),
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
            if (presentation.remainingLabel != null)
              presentation.remainingLabel!,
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
        : sources
              .where(
                (source) =>
                    source.name.toLowerCase() == serviceName.toLowerCase(),
              )
              .firstOrNull;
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
            if (presentation.remainingLabel != null)
              presentation.remainingLabel!,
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
          icon: Icon(
            isCompleted ? Icons.check_circle : Icons.check_circle_outline,
          ),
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
      return const CircleAvatar(child: Icon(Icons.movie_outlined));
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
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final tmdbData = ShowPayloadHelper.extractTmdbData(raw);

    final currentSeason =
        ShowPayloadHelper.asIntValue(raw['currentSeason']) ??
        ShowPayloadHelper.asIntValue(raw['season']) ??
        ShowPayloadHelper.asIntValue(raw['seasonNumber']);
    final currentEpisode =
        ShowPayloadHelper.asIntValue(raw['currentEpisode']) ??
        ShowPayloadHelper.asIntValue(raw['episode']) ??
        ShowPayloadHelper.asIntValue(raw['episodeNumber']);
    final totalSeasons =
        ShowPayloadHelper.asIntValue(raw['totalSeasons']) ??
        ShowPayloadHelper.asIntValue(raw['seasons']) ??
        ShowPayloadHelper.asIntValue(tmdbData?['number_of_seasons']);
    final episodesRemaining =
        ShowPayloadHelper.asIntValue(raw['episodesRemaining']) ??
        ShowPayloadHelper.asIntValue(raw['remainingEpisodes']) ??
        ShowPayloadHelper.estimateEpisodesRemaining(
          tmdbData,
          currentSeason ?? 1,
          currentEpisode ?? 0,
        );

    final upNextLabel = currentSeason != null && currentEpisode != null
        ? 'Up Next: S$currentSeason E$currentEpisode'
        : null;
    final seasonsLabel = totalSeasons != null
        ? '$totalSeasons season${totalSeasons == 1 ? '' : 's'}'
        : null;
    final remainingLabel = episodesRemaining != null
        ? '$episodesRemaining episode${episodesRemaining == 1 ? '' : 's'} remaining'
        : null;

    final posterUrl =
        ShowPayloadHelper.asStringValue(raw['posterUrl']) ??
        ShowPayloadHelper.asStringValue(raw['poster']) ??
        ShowPayloadHelper.asStringValue(raw['poster_path']) ??
        ShowPayloadHelper.asStringValue(raw['image']) ??
        ShowPayloadHelper.asStringValue(raw['imageUrl']) ??
        _tmdbService.posterUrlForPath(
          ShowPayloadHelper.asStringValue(tmdbData?['poster_path']),
        );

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
        .where(
          (source) => source.name.toLowerCase() == serviceName.toLowerCase(),
        )
        .firstOrNull;
    return matchingSource != null && !matchingSource.isActive;
  }

  Widget _buildLibraryTab(HomeSnapshot data) {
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
              : (_libraryBucketIndex == 1
                    ? 'Suspended Shows'
                    : 'Archived Shows'),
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
      activeProfileId: _activeProfileId,
      serverUrlController: _serverUrlController,
      tmdbApiKeyController: _tmdbApiKeyController,
      tmdbWatchRegionController: _tmdbWatchRegionController,
      useMdnsDiscovery: _useMdnsDiscovery,
      savingConfig: _savingConfig,
      isResettingDevice: _isResettingDevice,
      isSyncing: _isSyncing,
      onActiveProfileChanged: _onActiveProfileChanged,
      onCreateLocalProfile: _showCreateLocalProfileDialog,
      onRenameLocalProfile: () => _showRenameLocalProfileDialog(data.session),
      onDeleteLocalProfile: () => _confirmDeleteLocalProfile(data.session),
      onUseMdnsDiscoveryChanged: (value) {
        setState(() {
          _useMdnsDiscovery = value;
        });
      },
      onSaveConfig: _saveConfig,
      onClearTmdbApiKey: _clearTmdbApiKey,
      onResetDeviceData: _resetDeviceData,
      onManualSync: _performManualSync,
    );
  }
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
