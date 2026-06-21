import 'package:flutter/material.dart';

import 'src/auth/auth_service.dart';
import 'src/config/client_config.dart';
import 'src/config/config_precedence_service.dart';
import 'src/local/local_database.dart';
import 'src/local/local_models.dart';
import 'src/session/session_bootstrap.dart';
import 'src/session/session_models.dart';
import 'src/sync/background_sync_config.dart';
import 'src/sync/background_sync_service.dart';
import 'src/sync/local_sync_service.dart';
import 'src/sync/sync_client.dart';
import 'src/sync/timer_background_sync_scheduler.dart';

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

class _HomeScreenState extends State<_HomeScreen> {
  final _serverUrlController = TextEditingController();
  late final AuthService _authService;
  SessionBootstrapService? _bootstrapService;
  BackgroundSyncService? _backgroundSyncService;
  TimerBackgroundSyncScheduler? _backgroundSyncScheduler;
  late Future<_HomeSnapshot> _snapshotFuture;
  String? _activeProfileId;
  bool _useMdnsDiscovery = true;
  bool _savingConfig = false;
  bool _backgroundSyncEnabled = true;
  SyncIntervalDuration _backgroundSyncInterval = SyncIntervalDuration.minutes15;
  bool _isSyncing = false;
  DateTime? _lastSyncTime;

  @override
  void initState() {
    super.initState();
    _authService = AuthService(database: LocalDatabase.instance);
    _snapshotFuture = _initializeAndLoad();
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
    
    // Initialize background sync service
    _backgroundSyncService = BackgroundSyncService(
      database: LocalDatabase.instance,
    );
    
    // Create scheduler with a callback to build sync service on-demand
    _backgroundSyncScheduler = TimerBackgroundSyncScheduler(
      backgroundSyncService: _backgroundSyncService!,
      syncServiceProvider: _buildSyncService,
    );
    
    // Load background sync config and start scheduler
    final bgSyncConfig = await _backgroundSyncService!.getConfig();
    _backgroundSyncEnabled = bgSyncConfig.isEnabled;
    _backgroundSyncInterval = bgSyncConfig.interval;
    if (bgSyncConfig.isEnabled) {
      await _backgroundSyncScheduler!.start(bgSyncConfig);
    }
    
    // Load last sync time
    _lastSyncTime = await _backgroundSyncService!.getLastSyncTime();
    
    return _loadSnapshot();
  }
  
  Future<LocalSyncService> _buildSyncService() async {
    // Get current config and active profile from app state
    final config = await LocalDatabase.instance.getClientConfig();
    final activeProfileId = await LocalDatabase.instance.getSetting('session.activeProfileId') ?? 'flutter-demo-profile';
    
    // Build sync client with current auth state
    final syncClient = SyncClient(
      baseUrl: config.serverBaseUrl,
      deviceId: 'flutter-device', // TODO: Use unique device ID from settings
      authTokenProvider: () async => _authService.currentState.token,
    );
    
    return LocalSyncService(
      database: LocalDatabase.instance,
      syncClient: syncClient,
      profileId: activeProfileId,
    );
  }

  @override
  void dispose() {
    _backgroundSyncScheduler?.stop(); // Stop background sync
    _bootstrapService?.dispose();
    _serverUrlController.dispose();
    super.dispose();
  }

  Future<_HomeSnapshot> _loadSnapshot() async {
    await LocalDatabase.instance.initialize();
    final session = await _bootstrapService!.bootstrap();
    final effectiveProfileId = session.activeProfileId ?? 'flutter-demo-profile';
    final counts = await LocalDatabase.instance.getCounts(profileId: effectiveProfileId);
    final config = await LocalDatabase.instance.getClientConfig();
    _activeProfileId = session.activeProfileId;
    return _HomeSnapshot(
      counts: counts,
      config: config,
      session: session,
    );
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

  Future<void> _toggleBackgroundSync(bool enabled) async {
    if (_backgroundSyncService == null) return;
    setState(() {
      _backgroundSyncEnabled = enabled;
    });
    final config = BackgroundSyncConfig(
      isEnabled: enabled,
      interval: _backgroundSyncInterval,
    );
    await _backgroundSyncService!.setConfig(config);
    if (enabled) {
      await _backgroundSyncScheduler!.start(config);
    } else {
      await _backgroundSyncScheduler!.stop();
    }
  }

  Future<void> _changeBackgroundSyncInterval(SyncIntervalDuration? interval) async {
    if (_backgroundSyncService == null || interval == null) return;
    setState(() {
      _backgroundSyncInterval = interval;
    });
    final config = BackgroundSyncConfig(
      isEnabled: _backgroundSyncEnabled,
      interval: interval,
    );
    await _backgroundSyncService!.setConfig(config);
    if (_backgroundSyncEnabled) {
      await _backgroundSyncScheduler!.reschedule(config);
    }
  }

  Future<void> _performManualSync() async {
    if (_backgroundSyncService == null || _isSyncing) return;
    setState(() {
      _isSyncing = true;
    });
    try {
      final syncService = await _buildSyncService();
      await _backgroundSyncService!.performSync(syncService);
      await _backgroundSyncService!.recordSyncComplete();
      final lastSync = await _backgroundSyncService!.getLastSyncTime();
      if (mounted) {
        setState(() {
          _lastSyncTime = lastSync;
        });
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
                  'Background Sync',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enable background sync'),
                  value: _backgroundSyncEnabled,
                  onChanged: _toggleBackgroundSync,
                ),
                if (_backgroundSyncEnabled) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<SyncIntervalDuration>(
                    initialValue: _backgroundSyncInterval,
                    decoration: const InputDecoration(
                      labelText: 'Sync Interval',
                      border: OutlineInputBorder(),
                    ),
                    items: SyncIntervalDuration.values
                        .map(
                          (interval) => DropdownMenuItem<SyncIntervalDuration>(
                            value: interval,
                            child: Text(
                              interval == SyncIntervalDuration.minutes5
                                  ? 'Every 5 minutes'
                                  : interval == SyncIntervalDuration.minutes15
                                      ? 'Every 15 minutes'
                                      : interval == SyncIntervalDuration.minutes30
                                          ? 'Every 30 minutes'
                                          : interval == SyncIntervalDuration.hours1
                                              ? 'Every hour'
                                              : interval == SyncIntervalDuration.hours4
                                                  ? 'Every 4 hours'
                                                  : 'Every 24 hours',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: _changeBackgroundSyncInterval,
                  ),
                  const SizedBox(height: 8),
                  if (_lastSyncTime != null)
                    Text(
                      'Last sync: ${_lastSyncTime!.toString().split(".")[0]}',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    )
                  else
                    const Text(
                      'No sync yet',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  const SizedBox(height: 8),
                  ElevatedButton(
                    onPressed: _isSyncing ? null : _performManualSync,
                    child: Text(_isSyncing ? 'Syncing...' : 'Sync Now'),
                  ),
                ],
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
    required this.config,
    required this.session,
  });

  final LocalEntityCounts counts;
  final ClientAppConfig config;
  final SessionBootstrapResult session;
}
