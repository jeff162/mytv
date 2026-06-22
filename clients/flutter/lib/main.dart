import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'src/auth/auth_service.dart';
import 'src/config/client_config.dart';
import 'src/config/config_precedence_service.dart';
import 'src/device/device_identity_service.dart';
import 'src/local/local_database.dart';
import 'src/local/local_models.dart';
import 'src/scheduler/scheduler_service.dart';
import 'src/session/session_bootstrap.dart';
import 'src/session/session_models.dart';
import 'src/sync/local_sync_service.dart';
import 'src/sync/sync_client.dart';

void main() {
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
  final _uuid = const Uuid();
  late final AuthService _authService;
  late final DeviceIdentityService _deviceIdentityService;
  late final SchedulerService _schedulerService;
  SessionBootstrapService? _bootstrapService;
  late Future<_HomeSnapshot> _snapshotFuture;
  late final Future<String> _deviceIdFuture;
  String? _activeProfileId;
  bool _useMdnsDiscovery = true;
  bool _savingConfig = false;
  bool _isSyncing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _authService = AuthService(database: LocalDatabase.instance);
    _deviceIdentityService = DeviceIdentityService(database: LocalDatabase.instance);
    _schedulerService = SchedulerService(database: LocalDatabase.instance);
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
    await _authService.initialize();
    
    // Bootstrap config with precedence rules (env > app_settings > defaults)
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
    await _evaluateScheduledTasks();
    
    return _loadSnapshot();
  }

  Future<void> _evaluateScheduledTasks() async {
    final dueTasks = await _schedulerService.checkDueAndReturn();
    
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
        // Log but don't crash if a task fails
        debugPrint('Scheduled task ${task.id} failed: $e');
      }
    }
  }

  Future<void> _handleSyncTask() async {
    try {
      await _synchronizeNow();
    } catch (e) {
      debugPrint('Auto-sync failed: $e');
    }
  }

  void _handleDateRolloverTask() {
    if (mounted) {
      setState(() {
        _snapshotFuture = _loadSnapshot();
      });
    }
  }

  Future<void> _handleTmdbRefreshTask() async {
    final syncClient = await _buildSyncClient();
    final updatedCount = await syncClient.refreshShowsMetadata();
    if (updatedCount <= 0) {
      return;
    }

    final shows = await syncClient.fetchShows();
    for (final show in shows) {
      final id = show['id']?.toString();
      final profileId = show['profileId']?.toString();
      final title = show['title']?.toString();
      if (id == null || id.isEmpty || profileId == null || profileId.isEmpty || title == null || title.isEmpty) {
        continue;
      }

      await LocalDatabase.instance.upsertShow(
        LocalShow(
          id: id,
          profileId: profileId,
          title: title,
          status: show['status']?.toString() ?? 'watching',
          updatedAt: show['updatedAt']?.toString() ?? DateTime.now().toIso8601String(),
          service: show['service']?.toString(),
          isArchived: show['isArchived'] == true || show['isArchived'] == 1,
          rawJson: jsonEncode(show),
        ),
      );
    }

    if (!mounted) return;
    setState(() {
      _snapshotFuture = _loadSnapshot();
    });
  }
  
  Future<LocalSyncService> _buildSyncService() async {
    final activeProfileId = await _getStoredActiveProfileId() ?? 'flutter-demo-profile';
    final syncClient = await _buildSyncClient();

    return LocalSyncService(
      database: LocalDatabase.instance,
      syncClient: syncClient,
      profileId: activeProfileId,
    );
  }

  Future<SyncClient> _buildSyncClient() async {
    final config = await LocalDatabase.instance.getClientConfig();
    final deviceId = await _deviceIdFuture;
    return SyncClient(
      baseUrl: config.serverBaseUrl,
      deviceId: deviceId,
      authTokenProvider: () async => _authService.currentState.token,
      accountIdProvider: () async => _authService.currentState.accountId,
      profileIdProvider: _getStoredActiveProfileId,
    );
  }

  Future<String?> _getStoredActiveProfileId() async {
    return LocalDatabase.instance.getSetting('session.activeProfileId');
  }

  Future<void> _synchronizeNow() async {
    final syncService = await _buildSyncService();
    await syncService.pushQueuedOperations();
    final lastCursor = await LocalDatabase.instance.getSetting('sync.lastCursor');
    final cursorInt = int.tryParse(lastCursor ?? '0') ?? 0;
    final result = await syncService.pullAndApply(since: cursorInt);
    await LocalDatabase.instance.setSetting(
      key: 'sync.lastCursor',
      value: result.cursor.toString(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bootstrapService?.dispose();
    _serverUrlController.dispose();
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
    _activeProfileId = session.activeProfileId;
    return _HomeSnapshot(
      counts: counts,
      shows: shows,
      sources: sources,
      recommendations: recommendations,
      contacts: contacts,
      config: config,
      session: session,
    );
  }

  Future<void> _showCreateShowDialog() async {
    final titleController = TextEditingController();
    final serviceController = TextEditingController();
    final statusController = TextEditingController(text: 'watching');

    final created = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Add Show'),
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
                await _createLocalShow(
                  title: title,
                  service: service.isEmpty ? null : service,
                  status: status.isEmpty ? 'watching' : status,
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
  }) async {
    final profileId = await _getStoredActiveProfileId() ?? 'flutter-demo-profile';
    final now = DateTime.now().toUtc().toIso8601String();
    final showId = _uuid.v4();
    final operationId = _uuid.v4();
    final payload = <String, Object?>{
      'id': showId,
      'profileId': profileId,
      'title': title,
      'service': service,
      'status': status,
      'isArchived': false,
      'updatedAt': now,
    };

    await LocalDatabase.instance.upsertShow(
      LocalShow(
        id: showId,
        profileId: profileId,
        title: title,
        status: status,
        updatedAt: now,
        service: service,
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
    final payload = <String, Object?>{
      'id': show.id,
      'profileId': show.profileId,
      'title': title,
      'service': service,
      'status': status,
      'isArchived': isArchived,
      'updatedAt': now,
    };

    await LocalDatabase.instance.upsertShow(
      LocalShow(
        id: show.id,
        profileId: show.profileId,
        title: title,
        status: status,
        updatedAt: now,
        service: service,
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

  Widget _buildRecommendationSection(List<LocalRecommendation> recommendations) {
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
          ...recommendations.map(_buildRecommendationCard),
      ],
    );
  }

  Widget _buildRecommendationCard(LocalRecommendation recommendation) {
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
          ].join(' • '),
        ),
        trailing: PopupMenuButton<String>(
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
    return Card(
      child: ListTile(
        title: Text(source.name),
        subtitle: Text(_buildSourceSubtitle(source)),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            switch (value) {
              case 'edit':
                _showEditSourceDialog(source);
                break;
              case 'toggle':
                _toggleSourceActive(source);
                break;
              case 'delete':
                _confirmDeleteSource(source);
                break;
            }
          },
          itemBuilder: (context) => [
            const PopupMenuItem<String>(
              value: 'edit',
              child: Text('Edit'),
            ),
            PopupMenuItem<String>(
              value: 'toggle',
              child: Text(source.isActive ? 'Disable' : 'Enable'),
            ),
            const PopupMenuItem<String>(
              value: 'delete',
              child: Text('Delete'),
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

  Widget _buildShowSection(List<LocalShow> shows) {
    return Column(
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Local Shows',
                style: TextStyle(fontWeight: FontWeight.bold),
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
          const Text('No local shows yet. Add one here to test local-first editing and sync queueing.')
        else
          ...shows.map(_buildShowCard),
      ],
    );
  }

  Widget _buildShowCard(LocalShow show) {
    return Card(
      child: ListTile(
        title: Text(show.title),
        subtitle: Text(
          [
            show.status,
            if (show.service != null && show.service!.isNotEmpty) show.service!,
            if (show.isArchived) 'archived',
          ].join(' • '),
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            switch (value) {
              case 'edit':
                _showEditShowDialog(show);
                break;
              case 'archive':
                _toggleArchived(show);
                break;
              case 'delete':
                _confirmDeleteShow(show);
                break;
            }
          },
          itemBuilder: (context) => [
            const PopupMenuItem<String>(
              value: 'edit',
              child: Text('Edit'),
            ),
            PopupMenuItem<String>(
              value: 'archive',
              child: Text(show.isArchived ? 'Restore' : 'Archive'),
            ),
            const PopupMenuItem<String>(
              value: 'delete',
              child: Text('Delete'),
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
    if (rawUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Server URL cannot be empty.')),
      );
      return;
    }

    setState(() {
      _savingConfig = true;
    });

    try {
      await LocalDatabase.instance.saveClientConfig(
        ClientAppConfig(
          serverBaseUrl: rawUrl,
          useMdnsDiscovery: _useMdnsDiscovery,
        ),
      );
      if (!mounted) return;
      setState(() {
        _snapshotFuture = _loadSnapshot();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Client config saved locally.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _savingConfig = false;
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
    return Scaffold(
      appBar: AppBar(title: const Text('MyTV Flutter Client')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: FutureBuilder<_HomeSnapshot>(
          future: _snapshotFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Text('Failed to initialize local database: ${snapshot.error}');
            }

            final data = snapshot.data!;
            final counts = data.counts;
            final shows = data.shows;
            final sources = data.sources;
            final recommendations = data.recommendations;
            final contacts = data.contacts;
            final config = data.config;
            final session = data.session;

            if (_serverUrlController.text.isEmpty) {
              _serverUrlController.text = config.serverBaseUrl;
              _useMdnsDiscovery = config.useMdnsDiscovery;
            }

            _activeProfileId ??= session.activeProfileId;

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
                if (session.profiles.isEmpty)
                  const Text('No profiles found yet. Create one from the web app/server settings.')
                else
                  DropdownButtonFormField<String>(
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
                const SizedBox(height: 24),
                const Text(
                  'Client Configuration',
                  style: TextStyle(fontWeight: FontWeight.bold),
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
                const SizedBox(height: 8),
                ElevatedButton(
                  onPressed: _savingConfig ? null : _saveConfig,
                  child: Text(_savingConfig ? 'Saving...' : 'Save Client Config'),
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
                const SizedBox(height: 24),
                _buildShowSection(shows),
                const SizedBox(height: 24),
                _buildSourceSection(sources),
                const SizedBox(height: 24),
                _buildRecommendationSection(recommendations),
                const SizedBox(height: 24),
                _buildContactSection(contacts),
              ],
            );
          },
        ),
      ),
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
    required this.session,
  });

  final LocalEntityCounts counts;
  final List<LocalShow> shows;
  final List<LocalSource> sources;
  final List<LocalRecommendation> recommendations;
  final List<LocalContact> contacts;
  final ClientAppConfig config;
  final SessionBootstrapResult session;
}
