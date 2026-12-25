// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../config/client_config.dart';
import '../device/device_identity_service.dart';
import '../discovery/server_discovery_service.dart';
import '../local/local_database.dart';
import '../local/local_models.dart';
import '../server/server_connection_service.dart';
import '../sync/profile_upload_queue.dart';
import '../sync/sync_reset_store.dart';
import 'profile_avatar.dart';
import 'session_models.dart';

export '../server/server_connection_service.dart'
    show SessionBootstrapException, ServerIdentityMismatchException;

class SessionBootstrapService {
  SessionBootstrapService({
    required this.database,
    this.discoveryService = const ServerDiscoveryService(),
    ServerConnectionService? serverConnectionService,
    http.Client? httpClient,
    this.startupNetworkBudget = const Duration(milliseconds: 750),
  }) : serverConnectionService =
           serverConnectionService ??
           ServerConnectionService(
             database: database,
             discoveryService: discoveryService,
             httpClient: httpClient,
           );

  final LocalDatabase database;
  final ServerDiscoveryService discoveryService;
  final ServerConnectionService serverConnectionService;

  /// How long startup waits for the server before it falls back to this
  /// device's stored data. Tests about what the server answers set one no
  /// busy machine reaches.
  final Duration startupNetworkBudget;
  static const _uuid = Uuid();
  static const String _localProfilesKey = 'session.localProfilesJson';
  static const String _serverProfilesKey = 'session.serverProfilesJson';

  /// The ids of the server profiles added to this device, which are the
  /// ones its chooser lists. It may also hold ids of profiles that were
  /// only on this device, which is harmless: only server profiles are
  /// filtered by it.
  static const String _addedProfileIdsKey = 'session.addedProfileIdsJson';
  static const String serverInstanceIdKey =
      ServerConnectionService.serverInstanceIdKey;
  static const String serverNameKey = ServerConnectionService.serverNameKey;
  static const String serverResolvedBaseUrlKey =
      ServerConnectionService.serverResolvedBaseUrlKey;
  static const String _deviceIdKey = 'device.id';
  static const Duration explicitConnectBudget = Duration(seconds: 8);
  static const Duration _requestTimeout = Duration(seconds: 5);
  static const Duration _rediscoveryBudget = Duration(seconds: 2);

  Future<SessionBootstrapResult> bootstrap() async {
    final clientConfig = await serverConnectionService.stableConfig();
    final startupConfig = await serverConnectionService.requestConfig();
    final fallback = await _fallbackSession();

    try {
      return await _bootstrapFromServer(
        clientConfig: startupConfig,
      ).timeout(startupNetworkBudget);
    } on Object catch (error) {
      final rediscovered = await _bootstrapFromRediscoveredServer(
        clientConfig: clientConfig,
      );
      if (rediscovered != null) return rediscovered;
      if (error is! ServerIdentityMismatchException) return fallback;
      return await _fallbackSession(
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
    final result = await _bootstrapFromServer(
      clientConfig: connectConfig,
      allowServerIdentityChange: allowServerIdentityChange,
    ).timeout(timeout);
    if (transientBaseUrl != null && transientBaseUrl.isNotEmpty) {
      await serverConnectionService.rememberResolvedBaseUrl(transientBaseUrl);
    }
    return result;
  }

  Future<SessionBootstrapResult?> _bootstrapFromRediscoveredServer({
    required ClientAppConfig clientConfig,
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
        ).timeout(startupNetworkBudget);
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
    bool allowServerIdentityChange = false,
  }) async {
    // The negotiation refuses a different server before anything is
    // stored, so reaching one does not overwrite this one's cached
    // profiles and settings.
    final expectedInstanceId = await serverConnectionService
        .expectedInstanceId();
    final negotiation = await serverConnectionService.negotiate(
      clientConfig.serverBaseUrl,
      allowIdentityChange: allowServerIdentityChange,
    );
    final configJson = negotiation.config;
    // For the server just negotiated with, which may be one the user is
    // switching to; a refusal reaches [bootstrap] as a mismatch, which asks
    // the switch question itself.
    final server = negotiation.client;
    final instanceId = (configJson['instanceId'] as String?) ?? '';
    final serverName = _stringOrDefault(configJson['serverName'], 'MyTV');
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
      server: server,
      path: '/api/profiles',
    );

    final serverProfiles = (await _withPendingProfileEdits(
      profilesJson.map(AppProfile.fromJson).toList(),
    ))..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    // Read before the list is stored, from the list this device had.
    final givenAway = sameServerAsCached
        ? await _profilesGivenAway(serverProfiles)
        : <ProfileGivenAway>[];
    // On a switch too: the old server may be gone (restored from another
    // system's backup), and a profile hidden with it would leave its data
    // here with no way to reach it.
    final removedFromServer = sameServerAsCached || switchedServer
        ? await _keepProfilesRemovedFromServer(
            serverProfiles,
            server: sameServerAsCached ? server : null,
            givenAway: givenAway,
          )
        : const <AppProfile>[];
    // The new server's household list, if it has one, is another one. Before
    // the server is remembered, so no sync can mix the two.
    if (switchedServer) {
      await setHouseholdSourcesAside(database);
      // With no profile here on the list, a copy can still wait for changes
      // to be sent after a leave. They were meant for the old server's list.
      if (!await householdSourcesUsedHere(database)) {
        await database.deleteAllProfileData(householdSourceScopeId);
      }
    }
    // A profile this device synced with the old server that the new one
    // also has: this device's copy came from elsewhere, so its next sync
    // asks whether to reload it or keep it, as after a reset. One this
    // device has synced with the new server before is left to the usual
    // generation check.
    final syncedElsewhere = switchedServer
        ? await _profilesUsedHere(serverProfiles)
        : const <AppProfile>[];
    await _storeProfiles(database, _serverProfilesKey, serverProfiles);
    final localProfiles = _parseLocalProfiles(
      await database.getSetting(_localProfilesKey),
    );
    final added = await _addedProfileIds(database, serverProfiles);
    final profiles = _uniqueProfiles([
      ...localProfiles,
      ...serverProfiles.where((profile) => added.contains(profile.id)),
    ]);
    final deviceOnlyProfileIds = _deviceOnlyIds(localProfiles, serverProfiles);
    final waitingToJoinProfileIds = _waitingToJoinIds(
      localProfiles,
      serverProfiles,
    );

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
      instanceId: instanceId,
      mdnsName: configJson['mdnsName'] as String?,
      serverName: serverName,
      canProvideTmdbKey: configJson['canProvideTmdbKey'] == true,
      profiles: profiles,
      serverProfiles: serverProfiles,
      activeProfileId: activeProfileId,
      deviceOnlyProfileIds: deviceOnlyProfileIds,
      waitingToJoinProfileIds: waitingToJoinProfileIds,
      profilesRemovedFromServer: removedFromServer,
      profilesGivenAway: givenAway,
    );
  }

  /// The profiles added to this device that belonged to it as it last
  /// loaded them and that [listed], the server's list now, gives to
  /// another device or leaves unowned: the web app changed the owner while
  /// this device was away (`server/services/profileOwner.ts`). Nothing else
  /// tells the device, so its user hears it from here. A profile it
  /// removed is left out, as no concern of its user's.
  Future<List<ProfileGivenAway>> _profilesGivenAway(
    List<AppProfile> listed,
  ) async {
    final deviceId = await database.getSetting(_deviceIdKey);
    final cached = {
      for (final profile in _parseProfiles(
        await database.getSetting(_serverProfilesKey),
      ))
        profile.id: profile,
    };
    final added = await _addedProfileIds(database, cached.values.toList());
    return [
      for (final profile in listed)
        if (added.contains(profile.id) &&
            _belongsTo(cached[profile.id], deviceId) &&
            !_belongsTo(profile, deviceId))
          ProfileGivenAway(profile),
    ];
  }

  static bool _belongsTo(AppProfile? profile, String? deviceId) =>
      profile != null &&
      deviceId != null &&
      profile.ownerKind == 'device' &&
      profile.ownerDeviceId == deviceId;

  /// Finds profiles this device had cached from the server that the server
  /// no longer lists, usually because they were deleted there. One this
  /// device has used (the active profile, or one with data here) goes back
  /// to device-only with its data rather than vanishing from the chooser;
  /// see [keepOnDeviceOnly]. One never used here is simply dropped, as
  /// there is nothing of it to keep. So is one another device took local,
  /// which [server], the server this device knows, still registers (see
  /// [takenLocalElsewhere]); on a switch to another server there is none
  /// to ask. One of those that belonged to this device was given to the
  /// device that took it local, and is added to [givenAway].
  Future<List<AppProfile>> _keepProfilesRemovedFromServer(
    List<AppProfile> serverProfiles, {
    required ServerClient? server,
    required List<ProfileGivenAway> givenAway,
  }) async {
    final listedIds = {for (final profile in serverProfiles) profile.id};
    final cached = _parseProfiles(
      await database.getSetting(_serverProfilesKey),
    );
    final activeProfileId = await database.getSetting(
      'session.activeProfileId',
    );
    Map<String, String?>? registered;
    Future<Map<String, String?>> registrations() async =>
        registered ??= await _registeredPrivateProfiles(server);
    final deviceId = await database.getSetting(_deviceIdKey);
    final kept = <AppProfile>[];
    for (final profile in cached) {
      if (listedIds.contains(profile.id)) continue;
      if (!await _usedHere(profile.id, activeProfileId)) {
        await _forgetAddedProfile(database, profile.id);
        continue;
      }
      final registration = await registrations();
      if (await takenLocalElsewhere(
        database,
        takenLocalBy: registration[profile.id],
      )) {
        if (_belongsTo(profile, deviceId)) {
          givenAway.add(ProfileGivenAway(profile, takenLocal: true));
        }
        await dropProfileTakenLocal(database, profile.id);
        continue;
      }
      final keptProfile = await keepOnDeviceOnly(database, profile.id);
      if (keptProfile != null) kept.add(keptProfile);
    }
    return kept;
  }

  /// The private profiles [server] registers, by id, each with the device
  /// that took it local when the registration records one. None when it
  /// cannot say, so a profile that disappeared is kept as before.
  Future<Map<String, String?>> _registeredPrivateProfiles(
    ServerClient? server,
  ) async {
    if (server == null) return const {};
    try {
      final recipients = await _getJsonList(
        server: server,
        path: '/api/share/recipients',
      );
      return {
        for (final recipient in recipients)
          if (recipient['private'] == true)
            recipient['id'] as String: recipient['takenLocalBy'] as String?,
      };
    } on Object catch (error) {
      debugPrint('Could not read the registered private profiles: $error');
      return const {};
    }
  }

  /// Whether a server profile the server no longer has was taken local by
  /// another device: [takenLocalBy], as its registration as private records
  /// (`server/services/profileTakeLocal.ts`). The device that took it local
  /// is never one to drop it, since only the step that makes it private
  /// there was cut short.
  ///
  /// A registration that names no device says nothing: a profile deleted on
  /// the server is kept as private by the first device to notice, which
  /// registers it too, and the deletion may have been a mistake. One from
  /// before the device was recorded reads the same, and a spare copy is the
  /// safer error.
  static Future<bool> takenLocalElsewhere(
    LocalDatabase database, {
    required String? takenLocalBy,
  }) async =>
      takenLocalBy != null &&
      takenLocalBy != await database.getSetting(_deviceIdKey);

  /// Takes a profile another device took local off this device, with
  /// everything it holds here and its unsent changes: the profile belongs to
  /// that device now, so nothing of it is kept as private here. Leaves no
  /// profile active when it was the active one, so the device asks who is
  /// watching.
  static Future<void> dropProfileTakenLocal(
    LocalDatabase database,
    String profileId,
  ) => database.transaction(() async {
    final serverProfiles = _parseProfiles(
      await database.getSetting(_serverProfilesKey),
    )..removeWhere((profile) => profile.id == profileId);
    await _storeProfiles(database, _serverProfilesKey, serverProfiles);
    await _forgetAddedProfile(database, profileId);
    await database.deleteAllProfileData(profileId);
    if (await database.getSetting('session.activeProfileId') == profileId) {
      await database.deleteSetting('session.activeProfileId');
    }
  });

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
  Future<bool> _usedHere(String profileId, String? activeProfileId) =>
      _usedOnDevice(database, profileId, activeProfileId);

  static Future<bool> _usedOnDevice(
    LocalDatabase database,
    String profileId,
    String? activeProfileId,
  ) async {
    if (profileId == activeProfileId) return true;
    final counts = await database.getCounts(profileId: profileId);
    return counts.shows + counts.recommendations + counts.contacts > 0;
  }

  /// The session from what this device has stored, without contacting the
  /// server. For use right after the server proved unreachable, when
  /// probing it again would only add a wait.
  Future<SessionBootstrapResult> offlineSession() async {
    return _fallbackSession();
  }

  Future<SessionBootstrapResult> _fallbackSession({
    ServerIdentityChange? serverIdentityChange,
  }) async {
    var activeProfileId = await database.getSetting('session.activeProfileId');
    final storedProfilesRaw = await database.getSetting(_localProfilesKey);
    final localProfiles = _parseLocalProfiles(storedProfilesRaw);
    final storedServerProfilesRaw = await database.getSetting(
      _serverProfilesKey,
    );
    final serverProfiles = _parseProfiles(storedServerProfilesRaw);
    final added = await _addedProfileIds(database, serverProfiles);
    final profiles = _uniqueProfiles([
      ...localProfiles,
      ...serverProfiles.where((profile) => added.contains(profile.id)),
    ]);

    final hasActiveProfile = profiles.any(
      (profile) => profile.id == activeProfileId,
    );
    if (!hasActiveProfile) {
      activeProfileId = null;
    }

    await _storeProfiles(database, _localProfilesKey, localProfiles);

    return SessionBootstrapResult(
      instanceId: '',
      mdnsName: null,
      serverName: 'MyTV',
      profiles: profiles,
      serverProfiles: serverProfiles,
      activeProfileId: activeProfileId,
      deviceOnlyProfileIds: _deviceOnlyIds(localProfiles, serverProfiles),
      waitingToJoinProfileIds: _waitingToJoinIds(localProfiles, serverProfiles),
      serverIdentityChange: serverIdentityChange,
    );
  }

  static List<AppProfile> _parseLocalProfiles(String? raw) =>
      _readProfiles(raw, _readLocalProfile);

  static List<AppProfile> _parseProfiles(String? raw) =>
      _readProfiles(raw, AppProfile.fromJson);

  static AppProfile _readLocalProfile(Map<String, Object?> json) {
    // An entry saved before profiles said whether they were private reads
    // as private: nobody chose to put it on a server, so it is not sent to
    // one on its own.
    final profile = AppProfile.fromJson({
      ...json,
      if (!json.containsKey('private')) 'private': true,
    });
    if (json.containsKey('ownerKind')) return profile;
    return AppProfile(
      id: profile.id,
      name: profile.name,
      initials: profile.initials,
      color: profile.color,
      ownerKind: 'device',
      ownerDeviceId: profile.ownerDeviceId,
      ownerDeviceName: profile.ownerDeviceName ?? 'This device',
      private: profile.private,
      searchForMatches: profile.searchForMatches,
    );
  }

  // Stored profile lists (the device-only and server ones):
  // - Read entry by entry, so one that can't be read (written by another
  //   version, say) leaves the rest readable.
  // - Saved by _storeProfiles, which first moves whatever can't be read to
  //   `<key>.unreadable`. The list is read without it, so saving the list as
  //   read would otherwise lose it, and a value that can't be read at all
  //   would be replaced by the empty list it reads as.

  static List<AppProfile> _readProfiles(
    String? raw,
    AppProfile Function(Map<String, Object?>) read,
  ) => [
    for (final entry in _decodeList(raw) ?? const []) ?_readEntry(entry, read),
  ];

  /// [raw] as a list, or null when it is something else.
  static List<Object?>? _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  static AppProfile? _readEntry(
    Object? entry,
    AppProfile Function(Map<String, Object?>) read,
  ) {
    if (entry is! Map) return null;
    try {
      final profile = read(entry.cast<String, Object?>());
      return profile.id.isNotEmpty && profile.name.isNotEmpty ? profile : null;
    } on TypeError {
      return null;
    }
  }

  static Future<void> _storeProfiles(
    LocalDatabase database,
    String key,
    Iterable<AppProfile> profiles,
  ) async {
    final raw = await database.getSetting(key);
    final entries = _decodeList(raw);
    final read = key == _localProfilesKey
        ? _readLocalProfile
        : AppProfile.fromJson;
    final unreadable = entries == null
        ? [raw!]
        : [
            for (final entry in entries)
              if (_readEntry(entry, read) == null) jsonEncode(entry),
          ];
    if (unreadable.isNotEmpty) {
      final asideKey = '$key.unreadable';
      final aside = await database.getSetting(asideKey);
      final kept = _decodeList(aside) ?? [aside];
      // An entry already kept is the same one read again: the list wasn't
      // saved after it was kept (the app stopped in between, say).
      final added = [
        for (final entry in unreadable)
          if (!kept.contains(entry)) entry,
      ];
      if (added.isNotEmpty) {
        await database.setSetting(
          key: asideKey,
          value: jsonEncode([...kept, ...added]),
        );
      }
      debugPrint('Moved what could not be read of $key to $asideKey.');
    }
    await database.setSetting(
      key: key,
      value: jsonEncode([for (final profile in profiles) profile.toJson()]),
    );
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

  /// The profiles on this device alone, private or waiting to join.
  static Future<List<AppProfile>> deviceOnlyProfiles(
    LocalDatabase database,
  ) async {
    final localProfiles = _parseLocalProfiles(
      await database.getSetting(_localProfilesKey),
    );
    final deviceOnly = _deviceOnlyIds(
      localProfiles,
      _parseProfiles(await database.getSetting(_serverProfilesKey)),
    );
    return [
      for (final profile in localProfiles)
        if (deviceOnly.contains(profile.id)) profile,
    ];
  }

  /// The profiles waiting to join the server: on this device alone and not
  /// private.
  static Future<List<AppProfile>> waitingToJoinProfiles(
    LocalDatabase database,
  ) async => [
    for (final profile in await deviceOnlyProfiles(database))
      if (!profile.private) profile,
  ];

  /// The private profiles on this device: on it alone, by the user's
  /// choice or because this device kept one the server lost.
  static Future<List<AppProfile>> privateProfiles(
    LocalDatabase database,
  ) async => [
    for (final profile in await deviceOnlyProfiles(database))
      if (profile.private) profile,
  ];

  /// Saves the name the user gave this device, on the device and on the
  /// profiles stored here that belong to it. A device-only profile has no
  /// server to correct its owner's name, and its registration sends the one
  /// stored here; the server renames its own when this device next syncs.
  static Future<void> saveDeviceName(LocalDatabase database, String name) =>
      database.transaction(() async {
        final identity = DeviceIdentityService(database: database);
        await identity.setDeviceName(name);
        final deviceId = await identity.getOrCreateDeviceId();
        final deviceName = await identity.getDeviceName();
        AppProfile renamed(AppProfile profile) =>
            profile.ownerKind == 'device' && profile.ownerDeviceId == deviceId
            ? profile.copyWith(ownerDeviceName: deviceName)
            : profile;
        for (final (key, parse) in [
          (_localProfilesKey, _parseLocalProfiles),
          (_serverProfilesKey, _parseProfiles),
        ]) {
          final stored = await database.getSetting(key);
          if (stored == null) continue;
          await _storeProfiles(
            database,
            key,
            parse(stored).map(renamed).toList(),
          );
        }
      });

  /// Sets whether a device-only profile is private. Returns the profile as
  /// saved, or null when it is not on this device alone.
  static Future<AppProfile?> setProfilePrivate(
    LocalDatabase database,
    String profileId, {
    required bool private,
  }) async {
    final localProfiles = _parseLocalProfiles(
      await database.getSetting(_localProfilesKey),
    );
    final index = localProfiles.indexWhere((p) => p.id == profileId);
    if (index < 0) return null;
    final updated = localProfiles[index].withPrivate(private);
    localProfiles[index] = updated;
    await _storeProfiles(database, _localProfilesKey, localProfiles);
    return updated;
  }

  /// Makes a profile the server no longer has device-only again, keeping
  /// its data, so it stops syncing and can be added to a server later. Its
  /// data is queued again (see [requeueProfileForUpload]) so adding it back
  /// restores it on the server. Returns the profile, or null if this device
  /// has no record of it; such an id is left alone, because queuing its
  /// rows on every attempt would pile up duplicates.
  ///
  /// One using the household source list goes on using it. If the server
  /// dropped the list with it, the next registration says so
  /// (`SyncOrchestrator.registerPrivateProfiles`).
  static Future<AppProfile?> keepOnDeviceOnly(
    LocalDatabase database,
    String profileId,
  ) => database.transaction(() async {
    final serverProfiles = _parseProfiles(
      await database.getSetting(_serverProfilesKey),
    );
    final localProfiles = _parseLocalProfiles(
      await database.getSetting(_localProfilesKey),
    );
    final found = [
      ...localProfiles,
      ...serverProfiles,
    ].where((candidate) => candidate.id == profileId).firstOrNull;
    if (found == null) return null;
    // Private, so it is not published again on its own: the server may
    // have lost it because someone deleted it there on purpose.
    final profile = found.withPrivate(true);

    serverProfiles.removeWhere((candidate) => candidate.id == profileId);
    localProfiles
      ..removeWhere((candidate) => candidate.id == profileId)
      ..add(profile);
    await _storeProfiles(database, _serverProfilesKey, serverProfiles);
    await _storeProfiles(database, _localProfilesKey, localProfiles);
    await requeueProfileForUpload(database, profileId);
    return profile;
  });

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

  static Set<String> _waitingToJoinIds(
    List<AppProfile> localProfiles,
    List<AppProfile> serverProfiles,
  ) {
    final deviceOnly = _deviceOnlyIds(localProfiles, serverProfiles);
    return {
      for (final profile in localProfiles)
        if (deviceOnly.contains(profile.id) && !profile.private) profile.id,
    };
  }

  /// The fields a device-made profile goes to the server with: the same id,
  /// so friends who added it by id still have it, its owner, and its
  /// settings.
  static Future<Map<String, Object?>> serverProfileFields(
    LocalDatabase database,
    AppProfile profile,
  ) async {
    return {
      'id': profile.id,
      'name': profile.name,
      'initials': ?profile.initials,
      'color': ?profile.color,
      'ownerKind': 'device',
      'ownerDeviceId':
          profile.ownerDeviceId ?? await database.getSetting(_deviceIdKey),
      'ownerDeviceName':
          profile.ownerDeviceName ??
          await DeviceIdentityService(database: database).getDeviceName(),
      'searchForMatches': profile.searchForMatches,
      if (profile.sharesHouseholdSources) ...{
        'useHouseholdSources': true,
        'householdJoinedAt': ?profile.householdJoinedAt,
      },
    };
  }

  /// Records a profile the server now has, as [serverProfile] (the server's
  /// row): it counts as a server profile here from now on, so it syncs, and
  /// is no longer device-only.
  static Future<void> recordProfileOnServer(
    LocalDatabase database,
    AppProfile serverProfile,
  ) async {
    final serverProfiles = _parseProfiles(
      await database.getSetting(_serverProfilesKey),
    )..removeWhere((existing) => existing.id == serverProfile.id);
    serverProfiles.add(serverProfile);
    await _storeProfiles(database, _serverProfilesKey, serverProfiles);
    final localProfiles = _parseLocalProfiles(
      await database.getSetting(_localProfilesKey),
    )..removeWhere((existing) => existing.id == serverProfile.id);
    await _storeProfiles(database, _localProfilesKey, localProfiles);
    await _addProfile(database, serverProfile.id);
  }

  /// The ids of the profiles added to this device. A device set up before
  /// the list was kept starts it with the server profiles it has used (the
  /// active one, or one with data here), so its chooser keeps the profiles
  /// its people use and drops the rest of the household's.
  static Future<Set<String>> _addedProfileIds(
    LocalDatabase database,
    List<AppProfile> serverProfiles,
  ) async {
    final raw = await database.getSetting(_addedProfileIdsKey);
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List<dynamic>) {
          return decoded.whereType<String>().toSet();
        }
      } catch (_) {
        // Rebuilt below.
      }
    }
    final activeProfileId = await database.getSetting(
      'session.activeProfileId',
    );
    final added = {
      for (final profile in serverProfiles)
        if (await _usedOnDevice(database, profile.id, activeProfileId))
          profile.id,
    };
    // Not kept until there is a server list to start from, since a device
    // loads its stored session before reaching the server.
    if (serverProfiles.isNotEmpty) await _saveAddedProfileIds(database, added);
    return added;
  }

  static Future<void> _saveAddedProfileIds(
    LocalDatabase database,
    Set<String> ids,
  ) => database.setSetting(
    key: _addedProfileIdsKey,
    value: jsonEncode(ids.toList()..sort()),
  );

  static Future<void> _addProfile(
    LocalDatabase database,
    String profileId,
  ) async {
    final added = await _addedProfileIds(
      database,
      _parseProfiles(await database.getSetting(_serverProfilesKey)),
    );
    if (added.add(profileId)) await _saveAddedProfileIds(database, added);
  }

  static Future<void> _forgetAddedProfile(
    LocalDatabase database,
    String profileId,
  ) async {
    final added = await _addedProfileIds(
      database,
      _parseProfiles(await database.getSetting(_serverProfilesKey)),
    );
    if (added.remove(profileId)) await _saveAddedProfileIds(database, added);
  }

  List<AppProfile> _uniqueProfiles(List<AppProfile> profiles) {
    final seen = <String>{};
    return [
      for (final profile in profiles)
        if (seen.add(profile.id)) profile,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// Makes [profileId] the active profile, which adds it to this device if
  /// it is a server profile not yet added.
  Future<void> setActiveProfileId(String profileId) async {
    await _addProfile(database, profileId);
    await database.setSetting(key: 'session.activeProfileId', value: profileId);
  }

  Future<AppProfile> createServerProfile({
    required String name,
    String? initials,
    String? color,
  }) async {
    final server = await serverConnectionService.settledClient();
    final deviceId = await database.getSetting(_deviceIdKey);
    final profileJson = await _postJson(
      server: server,
      path: '/api/profiles',
      body: {
        'name': name,
        'initials': initials,
        'color': color ?? randomProfileColor(),
        'ownerKind': 'device',
        'ownerDeviceId': deviceId,
        'ownerDeviceName': await _thisDeviceName(),
      },
    );
    return AppProfile.fromJson(profileJson);
  }

  Future<AppProfile> createLocalProfile({
    required String name,
    String? initials,
    String? color,
    bool private = true,
  }) async {
    final profiles = await _loadLocalProfilesForEditing();
    final profile = AppProfile(
      id: 'local-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      initials: initials,
      color: color ?? randomProfileColor(),
      ownerKind: 'device',
      ownerDeviceId: await database.getSetting(_deviceIdKey),
      ownerDeviceName: await _thisDeviceName(),
      private: private,
    );
    profiles.add(profile);
    await _saveLocalProfiles(profiles);
    return profile;
  }

  /// Saves a device-only profile's name, picture and whether it is
  /// private. Returns the saved profile, or null when it is no longer on
  /// this device.
  Future<AppProfile?> updateLocalProfile({
    required String profileId,
    required String name,
    required String? initials,
    required String? color,
    required bool private,
  }) async {
    final profiles = await _loadLocalProfilesForEditing();
    final index = profiles.indexWhere((profile) => profile.id == profileId);
    if (index < 0) {
      return null;
    }

    final updated = AppProfile.fromJson({
      ...profiles[index].toJson(),
      'name': name,
      'initials': initials,
      'color': color,
      'private': private,
    });
    profiles[index] = updated;
    await database.transaction(() async {
      await _saveLocalProfiles(profiles);
      await _dropQueuedChanges(database, profileId, const {
        'name',
        'initials',
        'color',
      });
    });
    return updated;
  }

  /// Saves a server profile's name and picture on this device and queues
  /// the change for the profile's next sync, like any other edit, so it
  /// works offline. Only the fields that changed are sent, because the
  /// server keeps the newest edit of each field: sending an unchanged one
  /// would undo a change made to it elsewhere in the meantime. Until the
  /// change is sent, [_withPendingProfileEdits] keeps it over the server's
  /// list.
  Future<AppProfile> saveServerProfileEdit({
    required AppProfile profile,
    required String name,
    required String? initials,
    required String color,
  }) async {
    final changes = <String, Object?>{
      if (name != profile.name) 'name': name,
      if (initials != profile.initials) 'initials': initials,
      if (color != profile.color) 'color': color,
    };
    final updated = AppProfile(
      id: profile.id,
      name: name,
      initials: initials,
      color: color,
      ownerKind: profile.ownerKind,
      ownerDeviceId: profile.ownerDeviceId,
      ownerDeviceName: profile.ownerDeviceName,
      useHouseholdSources: profile.useHouseholdSources,
      householdJoinedAt: profile.householdJoinedAt,
      searchForMatches: profile.searchForMatches,
    );
    if (changes.isEmpty) return updated;
    await _saveServerProfileChange(updated, changes);
    return updated;
  }

  /// Saves a server profile's Search for Matches as [saveServerProfileEdit]
  /// saves its name.
  Future<AppProfile> saveServerSearchForMatches(
    AppProfile profile,
    bool value,
  ) async {
    final updated = profile.copyWith(searchForMatches: value);
    if (value != profile.searchForMatches) {
      await _saveServerProfileChange(updated, {'searchForMatches': value});
    }
    return updated;
  }

  /// Saves a server profile joining or leaving the household source list
  /// at [at], queued like any profile edit. [leave] is what leaving does
  /// with its own list (`restore` or `copy`); [listsSent] says this device
  /// made the merge or copy itself and queued the rows, so the server does
  /// not repeat it.
  Future<AppProfile> saveServerHouseholdSources(
    AppProfile profile, {
    required bool use,
    String? leave,
    required bool listsSent,
    required int at,
  }) async {
    final updated = profile.copyWith(
      useHouseholdSources: use,
      householdJoinedAt: () => use ? at : null,
    );
    await _saveServerProfileChange(updated, {
      'useHouseholdSources': use,
      'householdLeave': ?leave,
      'householdListsSent': listsSent,
    }, at: at);
    return updated;
  }

  /// Keeps [updated] in the server profile list here and queues [changes]
  /// for the profile's next sync.
  Future<void> _saveServerProfileChange(
    AppProfile updated,
    Map<String, Object?> changes, {
    int? at,
  }) async {
    final now = at ?? DateTime.now().millisecondsSinceEpoch;
    await database.transaction(() async {
      final serverProfiles = _parseProfiles(
        await database.getSetting(_serverProfilesKey),
      );
      await _storeProfiles(database, _serverProfilesKey, [
        for (final cached in serverProfiles)
          cached.id == updated.id ? updated : cached,
      ]);
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: _uuid.v4(),
          profileId: updated.id,
          entityType: 'profile',
          entityId: updated.id,
          action: 'update',
          payloadJson: jsonEncode({
            'id': updated.id,
            ...changes,
            'updatedAt': now,
          }),
          createdAt: now,
        ),
      );
    });
  }

  /// Takes a change to [profileId]'s settings pulled from its sync log
  /// (Search for Matches, or joining or leaving the household source list)
  /// into the server profile list here. Returns whether it held one.
  static Future<bool> applyPulledProfileSettings(
    LocalDatabase database,
    String profileId,
    Map<String, Object?> payload,
  ) async {
    final search = payload['searchForMatches'];
    final use = payload['useHouseholdSources'];
    if (search is! bool && use is! bool) return false;
    final serverProfiles = _parseProfiles(
      await database.getSetting(_serverProfilesKey),
    );
    await _storeProfiles(database, _serverProfilesKey, [
      for (final cached in serverProfiles)
        cached.id != profileId
            ? cached
            : cached.copyWith(
                searchForMatches: search is bool ? search : null,
                useHouseholdSources: use is bool ? use : null,
                householdJoinedAt: use is bool
                    ? () => use ? (payload['updatedAt'] as num?)?.toInt() : null
                    : null,
              ),
    ]);
    return true;
  }

  /// Saves Search for Matches for a profile on this device alone. Returns
  /// the saved profile, or null when it is no longer on this device. The
  /// server learns it with the profile when it joins.
  Future<AppProfile?> saveLocalSearchForMatches(
    String profileId,
    bool value,
  ) async {
    final profiles = await _loadLocalProfilesForEditing();
    final index = profiles.indexWhere((profile) => profile.id == profileId);
    if (index < 0) return null;
    final updated = profiles[index].copyWith(searchForMatches: value);
    profiles[index] = updated;
    await database.transaction(() async {
      await _saveLocalProfiles(profiles);
      await _dropQueuedChanges(database, profileId, const {'searchForMatches'});
    });
    return updated;
  }

  /// Drops the changes to any of [fields] queued while [profileId] was on
  /// the server, for later ones made on this device alone: sent when the
  /// profile joins, they would undo them. A change is dropped whole, because
  /// name and picture are queued together and each setting on its own
  /// ([_saveServerProfileChange]).
  static Future<void> _dropQueuedChanges(
    LocalDatabase database,
    String profileId,
    Set<String> fields,
  ) async {
    final queued = await database.getQueuedOperations(
      profileId: profileId,
      limit: null,
      entityTypes: const {'profile'},
    );
    await database.markOperationsApplied([
      for (final item in queued)
        if ((jsonDecode(item.payloadJson ?? '{}') as Map).keys.any(
          fields.contains,
        ))
          item.operationId,
    ]);
    await database.purgeAppliedOperations(profileId: profileId);
  }

  /// Saves whether a profile on this device alone uses the household source
  /// list, from [at]. Nothing is queued: the server learns it from the
  /// profile's registration, or with the profile when it joins. No longer
  /// using the list also gives up a copy set aside,
  /// which goes with its last user here.
  static Future<void> saveLocalHouseholdSources(
    LocalDatabase database,
    String profileId, {
    required bool use,
    required int at,
  }) => database.transaction(() async {
    final profiles = _parseLocalProfiles(
      await database.getSetting(_localProfilesKey),
    );
    await _storeProfiles(database, _localProfilesKey, [
      for (final profile in profiles)
        profile.id != profileId
            ? profile
            : profile.copyWith(
                useHouseholdSources: use,
                householdJoinedAt: () => use ? at : null,
                householdSourcesAside: () => null,
              ),
    ]);
    await _dropQueuedChanges(database, profileId, const {
      'useHouseholdSources',
    });
    await _dropAnsweredHouseholdCopies(database, before: profiles);
  });

  /// Sets this device's copy of the household source list aside when that
  /// list is gone (the server has none any more, or is a different one), for
  /// the profiles on this device alone that use it: each goes on using the
  /// copy until its user says what to do with it
  /// ([AppProfile.householdSourcesAside]). Changes to it still unsent are in
  /// its rows already, and there is no list left to send them to.
  ///
  /// It has its own id, because profiles here may meanwhile use the new
  /// server's list, or start the list again, and the two would mix. Server
  /// profiles are left alone: the server says which list each uses.
  ///
  /// With no copy here, or an empty one, there is nothing to ask. Those
  /// profiles go back to their own lists, and are returned.
  static Future<List<AppProfile>> setHouseholdSourcesAside(
    LocalDatabase database,
  ) => database.transaction(() async {
    final localProfiles = _parseLocalProfiles(
      await database.getSetting(_localProfilesKey),
    );
    final using = [
      for (final profile in await deviceOnlyProfiles(database))
        if (profile.sharesHouseholdSources) profile,
    ];
    if (using.isEmpty) return const [];
    final copied = (await database.getSources(
      profileId: householdSourceScopeId,
    )).isNotEmpty;
    final asideId = '$householdSourceScopeId:${_uuid.v4()}';
    final usingIds = {for (final profile in using) profile.id};
    if (copied) {
      await database.moveSources(from: householdSourceScopeId, to: asideId);
    }
    await _storeProfiles(database, _localProfilesKey, [
      for (final profile in localProfiles)
        !usingIds.contains(profile.id)
            ? profile
            : copied
            ? profile.copyWith(householdSourcesAside: () => asideId)
            : profile.copyWith(
                useHouseholdSources: false,
                householdJoinedAt: () => null,
              ),
    ]);
    await database.deleteAllProfileData(householdSourceScopeId);
    return copied ? const [] : using;
  });

  /// Deletes the household copies set aside that [before] used and no
  /// profile here still does.
  static Future<void> _dropAnsweredHouseholdCopies(
    LocalDatabase database, {
    required List<AppProfile> before,
  }) async {
    final waiting = {
      for (final profile in _parseLocalProfiles(
        await database.getSetting(_localProfilesKey),
      ))
        profile.householdSourcesAside,
    };
    for (final id in {
      for (final profile in before) ?profile.householdSourcesAside,
    }.difference(waiting)) {
      await database.deleteAllProfileData(id);
    }
  }

  /// Whether any profile on this device uses the household source list it
  /// syncs, leaving out [exceptProfileId].
  static Future<bool> householdSourcesUsedHere(
    LocalDatabase database, {
    String? exceptProfileId,
  }) async =>
      [
        ...await addedServerProfiles(database),
        ...await deviceOnlyProfiles(database),
      ].any(
        (profile) =>
            profile.id != exceptProfileId && profile.sharesHouseholdSources,
      );

  /// Whether another profile uses the household source list, as far as this
  /// device knows: from the profiles it can see, and what the server last
  /// said ([SyncResetStore.householdUsedElsewhere]).
  static Future<bool> householdSourcesUsedByOthers(
    LocalDatabase database,
    AppProfile profile,
  ) async =>
      (await knownServerProfiles(
        database,
      )).any((other) => other.id != profile.id && other.useHouseholdSources) ||
      await householdSourcesUsedHere(database, exceptProfileId: profile.id) ||
      await SyncResetStore(database).householdUsedElsewhere(profile.id);

  /// The profile [profileId] as this device has it, with its unsent edits:
  /// a server profile or one on this device alone. Null when it has none.
  static Future<AppProfile?> storedProfile(
    LocalDatabase database,
    String profileId,
  ) async {
    final serverProfiles = _parseProfiles(
      await database.getSetting(_serverProfilesKey),
    );
    final localProfiles = _parseLocalProfiles(
      await database.getSetting(_localProfilesKey),
    );
    return [
      ...serverProfiles,
      ...localProfiles,
    ].where((profile) => profile.id == profileId).firstOrNull;
  }

  /// The id of the source list [profileId] uses on this device: the
  /// household list's or its own.
  static Future<String> sourceScopeId(
    LocalDatabase database,
    String profileId,
  ) async =>
      (await storedProfile(database, profileId))?.sourceScopeId ?? profileId;

  /// The server profiles added to this device, as it has them.
  static Future<List<AppProfile>> addedServerProfiles(
    LocalDatabase database,
  ) async {
    final serverProfiles = _parseProfiles(
      await database.getSetting(_serverProfilesKey),
    );
    final added = await _addedProfileIds(database, serverProfiles);
    return [
      for (final profile in serverProfiles)
        if (added.contains(profile.id)) profile,
    ];
  }

  /// Every server profile this device knows of, as it has them.
  static Future<List<AppProfile>> knownServerProfiles(
    LocalDatabase database,
  ) async => _parseProfiles(await database.getSetting(_serverProfilesKey));

  /// [serverProfiles] with this device's unsent profile edits applied, so
  /// a load from the server does not show an edit made here as undone
  /// until it is sent, as a pulled change waits for a queued one.
  Future<List<AppProfile>> _withPendingProfileEdits(
    List<AppProfile> serverProfiles,
  ) async {
    final result = <AppProfile>[];
    for (final profile in serverProfiles) {
      var current = profile.toJson();
      for (final item in await database.getQueuedOperations(
        profileId: profile.id,
        limit: null,
        entityTypes: const {'profile'},
      )) {
        final payload = jsonDecode(item.payloadJson ?? '{}');
        if (payload is! Map<String, dynamic>) continue;
        current = {
          ...current,
          for (final field in const [
            'name',
            'initials',
            'color',
            'searchForMatches',
            'useHouseholdSources',
          ])
            if (payload.containsKey(field)) field: payload[field],
          if (payload['useHouseholdSources'] case final bool use)
            'householdJoinedAt': use ? payload['updatedAt'] : null,
        };
      }
      result.add(AppProfile.fromJson(current));
    }
    return result;
  }

  /// Takes [profileId] off this device with everything it holds here: its
  /// rows, its queued changes and its sync state. A profile only on this
  /// device is gone; a server profile stays on the server and on its other
  /// devices, and can be added back. The active profile leaves no profile
  /// active, so the device asks who is watching.
  Future<void> removeProfileFromDevice(String profileId) async {
    final profiles = await _loadLocalProfilesForEditing();
    if (profiles.any((profile) => profile.id == profileId)) {
      final before = [...profiles];
      profiles.removeWhere((profile) => profile.id == profileId);
      await _saveLocalProfiles(profiles);
      await _dropAnsweredHouseholdCopies(database, before: before);
    }
    await _forgetAddedProfile(database, profileId);
    await database.deleteAllProfileData(profileId);
    if (await database.getSetting('session.activeProfileId') == profileId) {
      await database.deleteSetting('session.activeProfileId');
    }
  }

  /// The profiles saved as device-only. The active profile is not assumed
  /// to be one of them: it can be a server profile.
  Future<List<AppProfile>> _loadLocalProfilesForEditing() async {
    return _parseLocalProfiles(await database.getSetting(_localProfilesKey));
  }

  Future<void> _saveLocalProfiles(List<AppProfile> profiles) async {
    await _storeProfiles(database, _localProfilesKey, profiles);
  }

  Future<Map<String, Object?>> _postJson({
    required ServerClient server,
    required String path,
    required Map<String, Object?> body,
  }) async {
    final response = await server.httpClient
        .post(
          server.uri(path),
          headers: const {'content-type': 'application/json'},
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
    required ServerClient server,
    required String path,
  }) async {
    final response = await server.httpClient
        .get(server.uri(path))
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

  Future<String> _thisDeviceName() async {
    return DeviceIdentityService(database: database).getDeviceName();
  }

  String _stringOrDefault(Object? value, String fallback) {
    if (value is! String) return fallback;
    final trimmed = value.trim();
    return trimmed.isEmpty ? fallback : trimmed;
  }
}
