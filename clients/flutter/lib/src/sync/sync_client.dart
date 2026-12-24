// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../local/local_models.dart';
import '../recommendations/share_bundle.dart';
import '../server/server_connection_service.dart';
import '../session/session_models.dart';
import 'sync_types.dart';

class SyncClient {
  /// [server] comes from `ServerConnectionService.settledClient`.
  SyncClient({
    required this._server,
    required this.deviceId,
    required this.deviceName,
    required this.profileIdProvider,
    this.household = false,
  });

  /// A client for a test's fake server at [baseUrl].
  @visibleForTesting
  SyncClient.forTesting({
    required String baseUrl,
    required http.Client httpClient,
    required String deviceId,
    String deviceName = '',
    required Future<String?> Function() profileIdProvider,
    bool household = false,
  }) : this(
         // A test-only constructor building on another.
         // ignore: invalid_use_of_visible_for_testing_member
         server: ServerClient.forTesting(baseUrl, httpClient),
         deviceId: deviceId,
         deviceName: deviceName,
         profileIdProvider: profileIdProvider,
         household: household,
       );

  final ServerClient _server;
  final String deviceId;

  /// The name the user gave this device, or empty. It goes with every request
  /// that records the device on the server, so the web app can list it by name
  /// and a rename arrives with the next sync.
  final String deviceName;
  final Future<String?> Function() profileIdProvider;

  /// Whether the sync requests ([registerDevice], [updateCursor],
  /// [fetchGenerations], [fetchSnapshot], [pushOperations] and [pullOperations]) are for the
  /// household source list's log rather than the profile's. They still act
  /// as the profile, which must use the household list; a private profile
  /// has no other log on the server. The server keeps a private profile's use
  /// of the list per device, so these requests name this one.
  final bool household;

  http.Client get _httpClient => _server.httpClient;

  Future<Map<String, String>> _headers() async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    final profileId = await profileIdProvider();
    if (profileId != null && profileId.isNotEmpty) {
      headers['x-profile-id'] = profileId;
    }
    return headers;
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    return _server.uri(path).replace(queryParameters: query);
  }

  /// A sync request's address, naming the household log when it is for it.
  Uri _syncUri(String path, [Map<String, String>? query]) =>
      _uri(path, {...?query, if (household) 'scope': 'household'});

  Future<void> registerDevice({required String name}) async {
    final response = await _httpClient.post(
      _syncUri('/api/sync/devices'),
      headers: await _headers(),
      body: jsonEncode({'deviceId': deviceId, 'name': name}),
    );
    _expectSuccess(response);
  }

  Future<List<SyncDevice>> getDevices() async {
    final response = await _httpClient.get(
      _uri('/api/sync/devices'),
      headers: await _headers(),
    );
    final payload = _expectSuccess(response);
    final devicesJson = payload['devices'] as List<dynamic>? ?? <dynamic>[];
    return devicesJson
        .whereType<Map<String, Object?>>()
        .map(SyncDevice.fromJson)
        .toList();
  }

  /// The server's backup of every profile (`mytv-backup-full`), as the
  /// file's text. It is passed on untouched, so its integrity hash holds.
  Future<String> getFullBackup() async {
    final response = await _httpClient.get(
      _uri('/api/export', {'type': 'full'}),
      headers: await _headers(),
    );
    final payload = _expectSuccess(response);
    if (payload['type'] != 'mytv-backup-full') {
      throw SyncClientException(
        'The server did not return a full backup',
        response.statusCode,
      );
    }
    return response.body;
  }

  /// Imports [backup] into the active profile on the server with
  /// [strategy] (`replace`, `additive` or `recommendations`). The backup is
  /// sent as read, beside the options, so its integrity hash still holds.
  Future<void> importBackup({
    required Map<String, Object?> backup,
    required String strategy,
  }) async {
    final response = await _httpClient.post(
      _uri('/api/import'),
      headers: await _headers(),
      body: jsonEncode({'backup': backup, 'strategy': strategy}),
    );
    _expectSuccess(response);
  }

  /// Takes the active profile local to this device, which it belongs to:
  /// the server keeps only its registration for household sends
  /// (`server/services/profileTakeLocal.ts`).
  Future<void> takeProfileLocal() async {
    final response = await _httpClient.post(
      _uri('/api/sync/take-local'),
      headers: await _headers(),
      body: jsonEncode({'deviceId': deviceId}),
    );
    _expectSuccess(response);
  }

  /// Deletes the active profile's shows, sources, recommendations and
  /// friends on the server (the web's Delete All My Data).
  Future<void> deleteProfileData() async {
    final response = await _httpClient.delete(
      _uri('/api/data'),
      headers: await _headers(),
    );
    _expectSuccess(response);
  }

  Future<void> updateCursor({required int cursor}) async {
    final response = await _httpClient.patch(
      _syncUri('/api/sync/devices/$deviceId/cursor'),
      headers: await _headers(),
      body: jsonEncode({'cursor': cursor, 'deviceName': deviceName}),
    );
    _expectSuccess(response);
  }

  /// The log's current rows, cursor and generations, read together. The
  /// household log's rows are its sources alone.
  Future<ProfileSnapshot> fetchSnapshot() async {
    final response = await _httpClient.get(
      _syncUri('/api/sync/snapshot', {'deviceId': deviceId}),
      headers: await _headers(),
    );
    final snapshot = ProfileSnapshot.fromJson(_expectSuccess(response));
    if (snapshot == null) {
      throw SyncClientException(
        'The server did not return a profile snapshot',
        response.statusCode,
      );
    }
    return snapshot;
  }

  /// Adds the profile this client acts as to the server, with [operations]
  /// (everything queued for it) and this device's record, in one step.
  /// [profile] is the profile's id, name, picture and owner.
  Future<AddProfileResponse> addProfile({
    required Map<String, Object?> profile,
    required List<SyncOperation> operations,
  }) async {
    final response = await _httpClient.post(
      _uri('/api/sync/profiles'),
      headers: await _headers(),
      body: jsonEncode({
        'deviceId': deviceId,
        'deviceName': deviceName,
        'profile': profile,
        'operations': operations
            .map((operation) => operation.toJson())
            .toList(),
      }),
    );
    final added = AddProfileResponse.fromJson(_expectSuccess(response));
    if (added == null) {
      throw SyncClientException(
        'The server did not confirm the added profile',
        response.statusCode,
      );
    }
    return added;
  }

  /// The profile's current sync generations, and the server's current run
  /// (null from a server from before runs were recorded), and whether
  /// anything but this device's copy of the profile uses the household
  /// source list.
  ///
  /// [generation] (the log's), [cursor] and [start] are what this device last
  /// synced against. With them the server notices a database put back from
  /// an older copy, and raises every generation so this device and the
  /// others ask about it as after a restore.
  Future<
    ({
      SyncGenerations generations,
      ServerStart? serverStart,
      bool householdUsedElsewhere,
    })
  >
  fetchGenerations({int? generation, int? cursor, ServerStart? start}) async {
    final response = await _httpClient.get(
      _syncUri('/api/sync/generations', {
        'deviceId': deviceId,
        if (generation != null) 'generation': '$generation',
        if (cursor != null) 'cursor': '$cursor',
        if (start != null) ...{
          'startNumber': '${start.number}',
          'startId': start.id,
        },
      }),
      headers: await _headers(),
    );
    final payload = _expectSuccess(response);
    final generations = SyncGenerations.fromJson(payload['generations']);
    if (generations == null) {
      throw SyncClientException(
        'The server did not return its sync generations',
        response.statusCode,
      );
    }
    return (
      generations: generations,
      serverStart: ServerStart.fromJson(payload['serverStart']),
      householdUsedElsewhere: payload['householdSourcesInUse'] == true,
    );
  }

  /// [profileGeneration] and [householdSourcesGeneration] are the
  /// generations this device last synced against; the server refuses the
  /// changes if the log's (the profile's, or the household list's for a
  /// household client) differs. Left out, it is not checked.
  Future<SyncPushResponse> pushOperations({
    required List<SyncOperation> operations,
    required int cursor,
    int? profileGeneration,
    int? householdSourcesGeneration,
  }) async {
    final response = await _httpClient.post(
      _syncUri('/api/sync/push'),
      headers: await _headers(),
      body: jsonEncode({
        'deviceId': deviceId,
        'deviceName': deviceName,
        'cursor': cursor,
        'generations': {
          'profile': ?profileGeneration,
          'householdSources': ?householdSourcesGeneration,
        },
        'operations': operations
            .map((operation) => operation.toJson())
            .toList(),
      }),
    );
    final payload = _expectSuccess(response);
    return SyncPushResponse.fromJson(payload);
  }

  Future<PullSyncResponse> pullOperations({
    int since = 0,
    String? excludeDeviceId,
    int? limit,
    bool useDeviceCursor = true,
  }) async {
    final query = <String, String>{'since': '$since'};
    if (useDeviceCursor) query['deviceId'] = deviceId;
    if (excludeDeviceId != null && excludeDeviceId.isNotEmpty) {
      query['excludeDeviceId'] = excludeDeviceId;
    }
    if (limit != null) query['limit'] = '$limit';

    final response = await _httpClient.get(
      _syncUri('/api/sync/pull', query),
      headers: await _headers(),
    );
    final payload = _expectSuccess(response);
    return PullSyncResponse.fromJson(payload);
  }

  /// The titles the profile has on the server, each with the age of its
  /// details there.
  Future<ServerTitleIndex> fetchTitleIndex() async {
    final response = await _httpClient.get(
      _uri('/api/sync/titles'),
      headers: await _headers(),
    );
    final index = ServerTitleIndex.fromJson(_expectSuccess(response));
    if (index == null) {
      throw SyncClientException(
        'The server did not return its titles',
        response.statusCode,
      );
    }
    return index;
  }

  /// Sends the titles in [send], and returns those in [want].
  Future<TitleExchange> exchangeTitles({
    List<LocalTitle> send = const [],
    List<TitleId> want = const [],
  }) async {
    final response = await _httpClient.post(
      _uri('/api/sync/titles'),
      headers: await _headers(),
      body: jsonEncode({
        'send': [
          for (final title in send)
            {
              'mediaType': title.mediaType.name,
              'tmdbId': title.tmdbId,
              'fetchedAt': title.fetchedAt,
              'posterUrl': title.posterUrl,
              'tmdbData': title.details,
            },
        ],
        'want': [
          for (final id in want)
            {'mediaType': id.mediaType.name, 'tmdbId': id.tmdbId},
        ],
      }),
    );
    return readTitleExchange(_expectSuccess(response));
  }

  /// Sends shows to household members. The send carries [shows] as they
  /// are, keyed by this device's show id. The server leaves out what each
  /// recipient already has; the result says who got a send and who was
  /// skipped.
  Future<HouseholdSendResult> sendLocalRecommendations({
    required Map<String, ShareBundleShow> shows,
    required List<String> recipientProfileIds,
  }) async {
    final response = await _httpClient.post(
      _uri('/api/share/send-local'),
      headers: await _headers(),
      body: jsonEncode({
        'shows': _offeredShows(shows),
        'recipientProfileIds': recipientProfileIds,
      }),
    );
    return HouseholdSendResult.fromJson(_expectSuccess(response));
  }

  /// Which of [shows] each recipient already has, by show id, as the
  /// server would leave them out of a send.
  Future<Map<String, List<String>>> checkHouseholdRecipients({
    required Map<String, ShareBundleShow> shows,
    required List<String> recipientProfileIds,
  }) async {
    final response = await _httpClient.post(
      _uri('/api/share/household-check'),
      headers: await _headers(),
      body: jsonEncode({
        'shows': _offeredShows(shows),
        'recipientProfileIds': recipientProfileIds,
      }),
    );
    final payload = _expectSuccess(response);
    return {
      for (final row in (payload['recipients'] as List<dynamic>? ?? const []))
        if (row is Map && row['profileId'] is String)
          row['profileId'] as String: [
            for (final id in (row['has'] as List<dynamic>? ?? const []))
              if (id is String) id,
          ],
    };
  }

  static List<Map<String, Object?>> _offeredShows(
    Map<String, ShareBundleShow> shows,
  ) => [
    for (final MapEntry(key: id, value: show) in shows.entries)
      {'id': id, ...show.toJson()},
  ];

  /// Everyone the active profile can send to: household profiles and
  /// private profiles registered from devices, in the profile list's shape
  /// with `private` added.
  Future<List<Map<String, Object?>>> fetchHouseholdRecipients() async {
    return _fetchJsonList('/api/share/recipients');
  }

  /// Registers a private profile on the server by identity only (name,
  /// picture and device name), so the household can send to it and it can
  /// send, or updates that. Repeating it is safe.
  ///
  /// [useHouseholdSources] asks for this device's copy to use the household
  /// source list. `granted` is false when the server has no list for it to
  /// use, and `usedElsewhere` is whether anything else uses the list.
  Future<({bool granted, bool usedElsewhere})> registerPrivateProfile(
    AppProfile profile, {
    required bool useHouseholdSources,
  }) async {
    final response = await _httpClient.put(
      _uri('/api/share/private-profiles/${Uri.encodeComponent(profile.id)}'),
      headers: await _headers(),
      body: jsonEncode({
        'name': profile.name,
        'initials': profile.initials,
        'color': ?profile.color,
        'ownerDeviceName': profile.ownerDeviceName,
        'deviceId': deviceId,
        'useHouseholdSources': useHouseholdSources,
      }),
    );
    final payload = _expectSuccess(response);
    return (
      granted: payload['useHouseholdSources'] == true,
      usedElsewhere: payload['householdSourcesInUse'] == true,
    );
  }

  /// Removes a private profile's registration and the sends waiting to or
  /// from it, for its copy on this device. One already gone counts as
  /// removed.
  Future<void> unregisterPrivateProfile(String profileId) async {
    final response = await _httpClient.delete(
      _uri('/api/share/private-profiles/${Uri.encodeComponent(profileId)}', {
        'deviceId': deviceId,
      }),
      headers: await _headers(),
    );
    if (response.statusCode == 404) return;
    _expectSuccess(response);
  }

  /// Household sends waiting for the active profile, newest first.
  Future<List<Map<String, Object?>>> fetchHouseholdInbox() async {
    return _fetchJsonList('/api/share/inbox');
  }

  /// Accepts a household send on the server. Returns how many
  /// recommendations it created, which reach the device through sync, and
  /// how many shows it skipped as ones the profile already has.
  Future<({int imported, int skipped})> acceptHouseholdInboxItem(
    String id,
  ) async {
    final response = await _httpClient.post(
      _uri('/api/share/inbox/${Uri.encodeComponent(id)}/accept'),
      headers: await _headers(),
    );
    final payload = _expectSuccess(response);
    return (
      imported: payload['importedCount'] as int? ?? 0,
      skipped: payload['skippedCount'] as int? ?? 0,
    );
  }

  /// Tells the server a private profile imported a household send on this
  /// device, so the send goes. A send already gone (the answer to an
  /// earlier report was lost) counts as done.
  Future<void> reportHouseholdSendReceived(String id) async {
    final response = await _httpClient.post(
      _uri('/api/share/inbox/${Uri.encodeComponent(id)}/received'),
      headers: await _headers(),
    );
    if (response.statusCode == 404) return;
    _expectSuccess(response);
  }

  Future<void> declineHouseholdInboxItem(String id) async {
    final response = await _httpClient.post(
      _uri('/api/share/inbox/${Uri.encodeComponent(id)}/decline'),
      headers: await _headers(),
    );
    _expectSuccess(response);
  }

  Future<List<Map<String, Object?>>> _fetchJsonList(String path) async {
    final response = await _httpClient.get(
      _uri(path),
      headers: await _headers(),
    );
    final decoded = _decodeJsonResponse(response, expectedPath: path);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map<String, Object?>
          ? decoded['error'] as String? ??
                response.reasonPhrase ??
                'Request failed'
          : response.reasonPhrase ?? 'Request failed';
      throw SyncClientException(message, response.statusCode);
    }
    if (decoded is! List<dynamic>) {
      throw SyncClientException(
        'Invalid JSON list returned from $path',
        response.statusCode,
      );
    }
    return decoded
        .whereType<Map<String, dynamic>>()
        .map((row) => row.cast<String, Object?>())
        .toList();
  }

  Map<String, Object?> _expectSuccess(http.Response response) {
    final decoded = _decodeJsonResponse(response);
    if (decoded is! Map) {
      throw SyncClientException(
        'Expected JSON object from ${response.request?.url.path ?? 'sync endpoint'}',
        response.statusCode,
      );
    }
    final payload = decoded.cast<String, Object?>();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message =
          payload['error'] as String? ??
          response.reasonPhrase ??
          'Request failed';
      throw SyncClientException(
        message,
        response.statusCode,
        profileNotFound: payload['profileNotFound'] == true,
        takenLocalBy: payload['takenLocalBy'] as String?,
        householdSourcesNotUsed: payload['householdSourcesNotUsed'] == true,
        householdSourcesGone: payload['householdSourcesGone'] == true,
      );
    }
    return payload;
  }

  Object? _decodeJsonResponse(http.Response response, {String? expectedPath}) {
    try {
      return jsonDecode(response.body);
    } on FormatException {
      final bodyPreview = response.body.trimLeft();
      final looksLikeHtml =
          bodyPreview.startsWith('<!DOCTYPE html') ||
          bodyPreview.startsWith('<html');
      final endpoint =
          expectedPath ?? response.request?.url.path ?? 'sync endpoint';
      final detail = looksLikeHtml
          ? 'Expected JSON from $endpoint but received HTML. Check that the server URL points to the MyTV API server, not a web/dev frontend.'
          : 'Expected JSON from $endpoint but received an invalid response.';
      throw SyncClientException(detail, response.statusCode);
    }
  }
}

class SyncClientException implements Exception {
  SyncClientException(
    this.message,
    this.statusCode, {
    this.profileNotFound = false,
    this.takenLocalBy,
    this.householdSourcesNotUsed = false,
    this.householdSourcesGone = false,
  });

  final String message;
  final int statusCode;

  /// The server has no profile with the id this device synced as, for
  /// example because it was deleted there.
  final bool profileNotFound;

  /// With [profileNotFound]: the id of the device that took the profile
  /// local, when one did, so the server has only its registration.
  final String? takenLocalBy;

  /// The server refused the household log because the profile does not
  /// use the household source list there.
  final bool householdSourcesNotUsed;

  /// The server did not add a profile that uses the household source list,
  /// because it has no such list any more.
  final bool householdSourcesGone;

  @override
  String toString() => 'SyncClientException($statusCode): $message';
}
