// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';
import 'dart:async';

import 'package:http/http.dart' as http;

import '../auth/auth_models.dart';
import '../config/client_config.dart';
import '../device/device_identity_service.dart';
import '../discovery/server_discovery_service.dart';
import '../local/local_database.dart';
import '../server/server_connection_service.dart';
import '../sync/profile_upload_queue.dart';
import '../sync/sync_reset_store.dart';
import 'profile_share_secret_store.dart';
import 'session_models.dart';

class SessionBootstrapService {
  SessionBootstrapService({
    required this.database,
    required this.authState,
    this.discoveryService = const ServerDiscoveryService(),
    ServerConnectionService? serverConnectionService,
    http.Client? httpClient,
  }) : serverConnectionService =
           serverConnectionService ??
           ServerConnectionService(
             database: database,
             discoveryService: discoveryService,
           ),
       _httpClient = httpClient ?? http.Client();

  final LocalDatabase database;
  final AuthState authState;
  final ServerDiscoveryService discoveryService;
  final ServerConnectionService serverConnectionService;
  final http.Client _httpClient;
  static const String _localProfilesKey = 'session.localProfilesJson';
  static const String _serverProfilesKey = 'session.serverProfilesJson';
  static const String serverAccountSettingsKey =
      'session.serverAccountSettingsJson';
  static const String serverInstanceIdKey =
      ServerConnectionService.serverInstanceIdKey;
  static const String serverNameKey = ServerConnectionService.serverNameKey;
  static const String serverResolvedBaseUrlKey =
      ServerConnectionService.serverResolvedBaseUrlKey;
  static const String _deviceIdKey = 'device.id';
  static const Duration _startupNetworkBudget = Duration(milliseconds: 750);
  static const Duration explicitConnectBudget = Duration(seconds: 8);
  static const Duration _requestTimeout = Duration(seconds: 5);
  static const Duration _rediscoveryBudget = Duration(seconds: 2);

  Future<SessionBootstrapResult> bootstrap() async {
    final clientConfig = await serverConnectionService.stableConfig();
    final startupConfig = await serverConnectionService.requestConfig();
    final accountId = await _resolveAccountId();
    final fallback = await _fallbackSession(accountId: accountId);

    try {
      return await _bootstrapFromServer(
        clientConfig: startupConfig,
        accountId: accountId,
      ).timeout(_startupNetworkBudget);
    } on Object catch (error) {
      final rediscovered = await _bootstrapFromRediscoveredServer(
        clientConfig: clientConfig,
        accountId: accountId,
      );
      if (rediscovered != null) return rediscovered;
      if (error is! ServerIdentityMismatchException) return fallback;
      return await _fallbackSession(
        accountId: accountId,
        serverIdentityChange: ServerIdentityChange(
          instanceId: error.actualInstanceId,
          serverName: error.serverName,
        ),
      );
    }
  }

  Future<SessionBootstrapResult> connectToConfiguredServer({
    String? transientBaseUrl,
    bool allowServerIdentityChange = false,
    Duration timeout = explicitConnectBudget,
  }) async {
    final connectConfig = await serverConnectionService.requestConfig(
      transientBaseUrl: transientBaseUrl,
    );
    final accountId = await _resolveAccountId();
    final result = await _bootstrapFromServer(
      clientConfig: connectConfig,
      accountId: accountId,
      allowServerIdentityChange: allowServerIdentityChange,
    ).timeout(timeout);
    if (transientBaseUrl != null && transientBaseUrl.isNotEmpty) {
      await serverConnectionService.rememberResolvedBaseUrl(transientBaseUrl);
    }
    return result;
  }

  Future<SessionBootstrapResult?> _bootstrapFromRediscoveredServer({
    required ClientAppConfig clientConfig,
    required String accountId,
  }) async {
    try {
      final server = await serverConnectionService.rediscoverExpectedServer(
        timeout: _rediscoveryBudget,
      );
      if (server != null) {
        final stableConfig = clientConfig.copyWith(
          serverBaseUrl: server.baseUrl,
        );
        final connectConfig = clientConfig.copyWith(
          serverBaseUrl: server.resolvedBaseUrl,
        );
        final result = await _bootstrapFromServer(
          clientConfig: connectConfig,
          accountId: accountId,
        ).timeout(_startupNetworkBudget);
        await serverConnectionService.saveStableConfig(stableConfig);
        await serverConnectionService.rememberResolvedBaseUrl(
          server.resolvedBaseUrl,
        );
        return result;
      }
    } on Object {
      return null;
    }

    return null;
  }

  Future<SessionBootstrapResult> _bootstrapFromServer({
    required ClientAppConfig clientConfig,
    required String accountId,
    bool allowServerIdentityChange = false,
  }) async {
    final configJson = await _getJson(
      clientConfig: clientConfig,
      path: '/api/config',
      accountId: accountId,
    );
    // Checked before anything is stored, so reaching a different server
    // does not overwrite this one's cached profiles and settings.
    final instanceId = (configJson['instanceId'] as String?) ?? '';
    final serverName = _stringOrDefault(configJson['serverName'], 'MyTV');
    final expectedInstanceId = await serverConnectionService
        .expectedInstanceId();
    if (expectedInstanceId != null &&
        expectedInstanceId.isNotEmpty &&
        instanceId.isNotEmpty &&
        instanceId != expectedInstanceId &&
        !allowServerIdentityChange) {
      throw ServerIdentityMismatchException(
        expectedInstanceId: expectedInstanceId,
        actualInstanceId: instanceId,
        serverName: serverName,
      );
    }
    final sameServerAsCached =
        instanceId.isNotEmpty && instanceId == expectedInstanceId;
    // Allowed past the check above: the user chose to switch away from the
    // server this device last synced with.
    final switchedServer =
        expectedInstanceId != null &&
        expectedInstanceId.isNotEmpty &&
        instanceId.isNotEmpty &&
        instanceId != expectedInstanceId;

    final profilesJson = await _getJsonList(
      clientConfig: clientConfig,
      path: '/api/profiles',
      accountId: accountId,
    );
    final accountSettingsJson = await _getJson(
      clientConfig: clientConfig,
      path: '/api/account-settings',
      accountId: accountId,
    );
    final accountSettings = AccountSettingsSnapshot.fromJson(
      accountSettingsJson,
    );
    await database.setSetting(
      key: serverAccountSettingsKey,
      value: jsonEncode(accountSettings.toJson()),
    );

    final serverProfiles = profilesJson.map(AppProfile.fromJson).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    // On a switch too: the old server may be gone (restored from another
    // system's backup), and a profile hidden with it would leave its data
    // here with no way to reach it.
    final removedFromServer = sameServerAsCached || switchedServer
        ? await _keepProfilesRemovedFromServer(serverProfiles)
        : const <AppProfile>[];
    // A profile this device synced with the old server that the new one
    // also has: this device's copy came from elsewhere, so its next sync
    // asks whether to reload it or keep it, as after a reset. One this
    // device has synced with the new server before is left to the usual
    // generation check.
    final syncedElsewhere = switchedServer
        ? await _profilesUsedHere(serverProfiles)
        : const <AppProfile>[];
    await database.setSetting(
      key: _serverProfilesKey,
      value: jsonEncode(
        serverProfiles.map((profile) => profile.toJson()).toList(),
      ),
    );
    final localProfiles = _parseLocalProfiles(
      await database.getSetting(_localProfilesKey),
    );
    final profiles = _uniqueProfiles([...localProfiles, ...serverProfiles]);
    final deviceOnlyProfileIds = _deviceOnlyIds(localProfiles, serverProfiles);

    var activeProfileId = await database.getSetting('session.activeProfileId');
    if (activeProfileId == null ||
        profiles.every((profile) => profile.id != activeProfileId)) {
      activeProfileId = null;
    }

    if (instanceId.isNotEmpty) {
      await serverConnectionService.rememberServerIdentity(
        instanceId: instanceId,
        serverName: serverName,
      );
    }
    // Stored per server, so only once the new server is remembered.
    final resetStore = SyncResetStore(database);
    for (final profile in syncedElsewhere) {
      if (await resetStore.profileGeneration(profile.id) == null) {
        await resetStore.markResetPending(profile.id);
      }
    }

    return SessionBootstrapResult(
      accountId: accountId,
      instanceId: instanceId,
      mdnsName: configJson['mdnsName'] as String?,
      serverName: serverName,
      canProvideTmdbKey: configJson['canProvideTmdbKey'] == true,
      profiles: profiles,
      activeProfileId: activeProfileId,
      accountSettings: accountSettings,
      deviceOnlyProfileIds: deviceOnlyProfileIds,
      profilesRemovedFromServer: removedFromServer,
    );
  }

  /// Finds profiles this device had cached from the server that the server
  /// no longer lists, usually because they were deleted there. One this
  /// device has used (the active profile, or one with data here) goes back
  /// to device-only with its data rather than vanishing from the chooser;
  /// see [keepOnDeviceOnly]. One never used here is simply dropped, as
  /// there is nothing of it to keep.
  Future<List<AppProfile>> _keepProfilesRemovedFromServer(
    List<AppProfile> serverProfiles,
  ) async {
    final listedIds = {for (final profile in serverProfiles) profile.id};
    final cached = _parseProfiles(
      await database.getSetting(_serverProfilesKey),
    );
    final activeProfileId = await database.getSetting(
      'session.activeProfileId',
    );
    final kept = <AppProfile>[];
    for (final profile in cached) {
      if (listedIds.contains(profile.id)) continue;
      if (!await _usedHere(profile.id, activeProfileId)) continue;
      final keptProfile = await keepOnDeviceOnly(database, profile.id);
      if (keptProfile != null) kept.add(keptProfile);
    }
    return kept;
  }

  /// The profiles this device had cached from the server that [listed]
  /// also has and that were used here.
  Future<List<AppProfile>> _profilesUsedHere(List<AppProfile> listed) async {
    final listedIds = {for (final profile in listed) profile.id};
    final cached = _parseProfiles(
      await database.getSetting(_serverProfilesKey),
    );
    final activeProfileId = await database.getSetting(
      'session.activeProfileId',
    );
    return [
      for (final profile in cached)
        if (listedIds.contains(profile.id) &&
            await _usedHere(profile.id, activeProfileId))
          profile,
    ];
  }

  /// The active profile, or one with data here.
  Future<bool> _usedHere(String profileId, String? activeProfileId) async {
    if (profileId == activeProfileId) return true;
    final counts = await database.getCounts(profileId: profileId);
    return counts.shows + counts.recommendations + counts.contacts > 0;
  }

  /// The session from what this device has stored, without contacting the
  /// server. For use right after the server proved unreachable, when
  /// probing it again would only add a wait.
  Future<SessionBootstrapResult> offlineSession() async {
    return _fallbackSession(accountId: await _resolveAccountId());
  }

  Future<SessionBootstrapResult> _fallbackSession({
    required String accountId,
    ServerIdentityChange? serverIdentityChange,
  }) async {
    var activeProfileId = await database.getSetting('session.activeProfileId');
    final storedProfilesRaw = await database.getSetting(_localProfilesKey);
    final localProfiles = _parseLocalProfiles(storedProfilesRaw);
    final storedServerProfilesRaw = await database.getSetting(
      _serverProfilesKey,
    );
    final serverProfiles = _parseProfiles(storedServerProfilesRaw);
    final profiles = _uniqueProfiles([...localProfiles, ...serverProfiles]);

    final hasActiveProfile = profiles.any(
      (profile) => profile.id == activeProfileId,
    );
    if (!hasActiveProfile) {
      activeProfileId = null;
    }

    await database.setSetting(
      key: _localProfilesKey,
      value: jsonEncode(
        localProfiles.map((profile) => profile.toJson()).toList(),
      ),
    );

    return SessionBootstrapResult(
      accountId: accountId,
      instanceId: '',
      mdnsName: null,
      serverName: 'MyTV',
      profiles: profiles,
      activeProfileId: activeProfileId,
      deviceOnlyProfileIds: _deviceOnlyIds(localProfiles, serverProfiles),
      serverIdentityChange: serverIdentityChange,
    );
  }

  static List<AppProfile> _parseLocalProfiles(String? raw) {
    if (raw == null || raw.isEmpty) {
      return <AppProfile>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<dynamic>) {
        return <AppProfile>[];
      }

      return decoded
          .whereType<Map<String, dynamic>>()
          .map((row) {
            final json = row.cast<String, Object?>();
            final profile = AppProfile.fromJson(json);
            if (json.containsKey('originKind')) {
              return profile;
            }
            return AppProfile(
              id: profile.id,
              name: profile.name,
              avatar: profile.avatar,
              originKind: 'device',
              originDeviceId: profile.originDeviceId,
              originDeviceName: profile.originDeviceName ?? 'This device',
            );
          })
          .where((profile) => profile.id.isNotEmpty && profile.name.isNotEmpty)
          .toList();
    } catch (_) {
      return <AppProfile>[];
    }
  }

  static List<AppProfile> _parseProfiles(String? raw) {
    if (raw == null || raw.isEmpty) {
      return <AppProfile>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<dynamic>) {
        return <AppProfile>[];
      }

      return decoded
          .whereType<Map<String, dynamic>>()
          .map((row) => AppProfile.fromJson(row.cast<String, Object?>()))
          .where((profile) => profile.id.isNotEmpty && profile.name.isNotEmpty)
          .toList();
    } catch (_) {
      return <AppProfile>[];
    }
  }

  /// Whether [profileId] exists only on this device, so it must not sync
  /// until it is added to the server.
  static Future<bool> isDeviceOnlyProfile(
    LocalDatabase database,
    String profileId,
  ) async {
    final localProfiles = _parseLocalProfiles(
      await database.getSetting(_localProfilesKey),
    );
    final serverProfiles = _parseProfiles(
      await database.getSetting(_serverProfilesKey),
    );
    return _deviceOnlyIds(localProfiles, serverProfiles).contains(profileId);
  }

  /// Makes a profile the server no longer has device-only again, keeping
  /// its data, so it stops syncing and can be added to a server later. Its
  /// data is queued again (see [requeueProfileForUpload]) so adding it back
  /// restores it on the server. Returns the profile, or null if this device
  /// has no record of it; such an id is left alone, because queuing its
  /// rows on every attempt would pile up duplicates.
  static Future<AppProfile?> keepOnDeviceOnly(
    LocalDatabase database,
    String profileId,
  ) async {
    final serverProfiles = _parseProfiles(
      await database.getSetting(_serverProfilesKey),
    );
    final localProfiles = _parseLocalProfiles(
      await database.getSetting(_localProfilesKey),
    );
    final profile = [
      ...localProfiles,
      ...serverProfiles,
    ].where((candidate) => candidate.id == profileId).firstOrNull;
    if (profile == null) return null;

    serverProfiles.removeWhere((candidate) => candidate.id == profileId);
    if (localProfiles.every((candidate) => candidate.id != profileId)) {
      localProfiles.add(profile);
    }
    await database.setSetting(
      key: _serverProfilesKey,
      value: jsonEncode(serverProfiles.map((p) => p.toJson()).toList()),
    );
    await database.setSetting(
      key: _localProfilesKey,
      value: jsonEncode(localProfiles.map((p) => p.toJson()).toList()),
    );
    await requeueProfileForUpload(database, profileId);
    return profile;
  }

  static Set<String> _deviceOnlyIds(
    List<AppProfile> localProfiles,
    List<AppProfile> serverProfiles,
  ) {
    final serverIds = {for (final profile in serverProfiles) profile.id};
    return {
      for (final profile in localProfiles)
        if (!serverIds.contains(profile.id)) profile.id,
    };
  }

  /// Adds a profile made on this device to the connected server under the
  /// same id, with the share secret its friends already hold. It then
  /// counts as a server profile here, so its queued changes sync. Safe to
  /// repeat: a profile the server already has is not created again.
  Future<void> addProfileToServer(AppProfile profile) async {
    final clientConfig = await serverConnectionService.requestConfig();
    final accountId = await _resolveAccountId();
    Future<List<AppProfile>> fetchServerProfiles() async {
      final rows = await _getJsonList(
        clientConfig: clientConfig,
        path: '/api/profiles',
        accountId: accountId,
      );
      return rows.map(AppProfile.fromJson).toList();
    }

    var serverProfiles = await fetchServerProfiles();
    if (serverProfiles.every((existing) => existing.id != profile.id)) {
      final shareSecret = await ProfileShareSecretStore(
        database,
      ).read(profile.id);
      await _postJson(
        clientConfig: clientConfig,
        path: '/api/profiles',
        accountId: accountId,
        body: {
          'id': profile.id,
          'name': profile.name,
          'originKind': 'device',
          'originDeviceId':
              profile.originDeviceId ?? await database.getSetting(_deviceIdKey),
          'originDeviceName':
              profile.originDeviceName ?? await _originDeviceName(),
          'shareSecret': ?shareSecret,
        },
      );
      serverProfiles = await fetchServerProfiles();
    }

    await database.setSetting(
      key: _serverProfilesKey,
      value: jsonEncode(
        serverProfiles.map((existing) => existing.toJson()).toList(),
      ),
    );
    final localProfiles = await _loadLocalProfilesForEditing();
    localProfiles.removeWhere((existing) => existing.id == profile.id);
    await _saveLocalProfiles(localProfiles);
  }

  List<AppProfile> _uniqueProfiles(List<AppProfile> profiles) {
    final seen = <String>{};
    return [
      for (final profile in profiles)
        if (seen.add(profile.id)) profile,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Future<void> setActiveProfileId(String profileId) async {
    await database.setSetting(key: 'session.activeProfileId', value: profileId);
  }

  Future<AppProfile> createServerProfile({required String name}) async {
    final clientConfig = await serverConnectionService.requestConfig();
    final accountId = await _resolveAccountId();
    final deviceId = await database.getSetting(_deviceIdKey);
    final profileJson = await _postJson(
      clientConfig: clientConfig,
      path: '/api/profiles',
      accountId: accountId,
      body: {
        'name': name,
        'originKind': 'device',
        'originDeviceId': deviceId,
        'originDeviceName': await _originDeviceName(),
      },
    );
    return AppProfile.fromJson(profileJson);
  }

  Future<AppProfile> createLocalProfile({required String name}) async {
    final profiles = await _loadLocalProfilesForEditing();
    final profile = AppProfile(
      id: 'local-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      originKind: 'device',
      originDeviceId: await database.getSetting(_deviceIdKey),
      originDeviceName: await _originDeviceName(),
    );
    profiles.add(profile);
    await _saveLocalProfiles(profiles);
    await ProfileShareSecretStore(
      database,
    ).save(profile.id, ProfileShareSecretStore.newSecret());
    return profile;
  }

  Future<void> renameLocalProfile({
    required String profileId,
    required String name,
  }) async {
    final profiles = await _loadLocalProfilesForEditing();
    final index = profiles.indexWhere((profile) => profile.id == profileId);
    if (index < 0) {
      return;
    }

    profiles[index] = AppProfile(
      id: profiles[index].id,
      name: name,
      avatar: profiles[index].avatar,
      originKind: profiles[index].originKind,
      originDeviceId: profiles[index].originDeviceId,
      originDeviceName: profiles[index].originDeviceName,
    );
    await _saveLocalProfiles(profiles);
  }

  Future<bool> deleteLocalProfile(String profileId) async {
    final profiles = await _loadLocalProfilesForEditing();
    if (profiles.length <= 1) {
      return false;
    }

    profiles.removeWhere((profile) => profile.id == profileId);
    await _saveLocalProfiles(profiles);

    final activeProfileId = await database.getSetting(
      'session.activeProfileId',
    );
    if (activeProfileId == profileId && profiles.isNotEmpty) {
      await database.setSetting(
        key: 'session.activeProfileId',
        value: profiles.first.id,
      );
    }

    return true;
  }

  /// The profiles saved as device-only. The active profile is not assumed
  /// to be one of them: it can be a server profile.
  Future<List<AppProfile>> _loadLocalProfilesForEditing() async {
    return _parseLocalProfiles(await database.getSetting(_localProfilesKey));
  }

  Future<void> _saveLocalProfiles(List<AppProfile> profiles) async {
    await database.setSetting(
      key: _localProfilesKey,
      value: jsonEncode(profiles.map((profile) => profile.toJson()).toList()),
    );
  }

  Future<String> _resolveAccountId() async {
    return authState.accountId;
  }

  Future<Map<String, Object?>> _getJson({
    required ClientAppConfig clientConfig,
    required String path,
    required String accountId,
  }) async {
    final headers = _headers(accountId);
    final response = await _httpClient
        .get(_uri(clientConfig.serverBaseUrl, path), headers: headers)
        .timeout(_requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SessionBootstrapException(
        'Request failed for $path: ${response.statusCode} ${response.reasonPhrase}',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw SessionBootstrapException('Invalid JSON shape from $path');
    }
    return decoded.cast<String, Object?>();
  }

  Future<Map<String, Object?>> _postJson({
    required ClientAppConfig clientConfig,
    required String path,
    required String accountId,
    required Map<String, Object?> body,
  }) async {
    final headers = _headers(accountId);
    headers['content-type'] = 'application/json';
    final response = await _httpClient
        .post(
          _uri(clientConfig.serverBaseUrl, path),
          headers: headers,
          body: jsonEncode(body),
        )
        .timeout(_requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SessionBootstrapException(
        'Request failed for $path: ${response.statusCode} ${response.reasonPhrase}',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw SessionBootstrapException('Invalid JSON shape from $path');
    }
    return decoded.cast<String, Object?>();
  }

  Future<List<Map<String, Object?>>> _getJsonList({
    required ClientAppConfig clientConfig,
    required String path,
    required String accountId,
  }) async {
    final headers = _headers(accountId);
    final response = await _httpClient
        .get(_uri(clientConfig.serverBaseUrl, path), headers: headers)
        .timeout(_requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SessionBootstrapException(
        'Request failed for $path: ${response.statusCode} ${response.reasonPhrase}',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! List<dynamic>) {
      throw SessionBootstrapException('Invalid JSON list shape from $path');
    }
    return decoded
        .whereType<Map<String, dynamic>>()
        .map((row) => row.cast<String, Object?>())
        .toList();
  }

  Map<String, String> _headers(String accountId) {
    final headers = <String, String>{'x-account-id': accountId};
    if (authState.isAuthenticated &&
        authState.token != null &&
        authState.token!.isNotEmpty) {
      headers['authorization'] = 'Bearer ${authState.token}';
    }
    return headers;
  }

  Future<String> _originDeviceName() async {
    return DeviceIdentityService(database: database).getOrCreateDeviceName();
  }

  String _stringOrDefault(Object? value, String fallback) {
    if (value is! String) return fallback;
    final trimmed = value.trim();
    return trimmed.isEmpty ? fallback : trimmed;
  }

  Uri _uri(String baseUrl, String path) {
    final normalizedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$normalizedBase$path');
  }

  void dispose() {
    _httpClient.close();
  }
}

class SessionBootstrapException implements Exception {
  SessionBootstrapException(this.message);

  final String message;

  @override
  String toString() => 'SessionBootstrapException: $message';
}

class ServerIdentityMismatchException extends SessionBootstrapException {
  ServerIdentityMismatchException({
    required this.expectedInstanceId,
    required this.actualInstanceId,
    required this.serverName,
  }) : super(
         'Expected server $expectedInstanceId but reached $actualInstanceId ($serverName).',
       );

  final String expectedInstanceId;
  final String actualInstanceId;
  final String serverName;
}
