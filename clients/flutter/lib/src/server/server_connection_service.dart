// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:http/http.dart' as http;

import '../auth/auth_models.dart';
import '../config/client_config.dart';
import '../discovery/server_discovery_service.dart';
import '../generated/protocol.dart';
import '../generated/shared_messages.dart';
import '../local/local_database.dart';
import '../session/session_models.dart';

/// The owner of the connection to the household server: where it is, which
/// server this device knows, and whether the server at the address is that
/// one. A request can be made only with a [ServerClient], and only this
/// service makes one: [settledClient] for the server this device knows,
/// [negotiate] for the one loading the session reached. So nothing reaches
/// a server the device has not settled.
class ServerConnectionService {
  ServerConnectionService({
    required this.database,
    this.discoveryService = const ServerDiscoveryService(),
    AuthState Function()? authState,
    http.Client? httpClient,
    this.onServerChanged,
  }) : _authState = authState ?? (() => AuthState.localUnauthenticated),
       _httpClient = httpClient ?? http.Client();

  final LocalDatabase database;
  final ServerDiscoveryService discoveryService;
  final AuthState Function() _authState;
  final http.Client _httpClient;

  /// Called when [settledClient] finds a different server at the address,
  /// or the server refuses one of its client's requests as meant for
  /// another, so the user can be asked whether to switch. Not called for
  /// [negotiate] or its client: its caller, loading the session, asks
  /// itself.
  void Function(ServerIdentityChange change)? onServerChanged;

  /// Set while the server speaks another API protocol (`ApiProtocol`):
  /// which side needs updating. Requests are refused until it matches, so
  /// nothing syncs and queued changes wait. Cleared when a connection finds
  /// the protocols match again.
  final ValueNotifier<ProtocolMismatch?> protocolMismatch = ValueNotifier(null);

  static const String serverInstanceIdKey = 'server.instanceId';
  static const String serverNameKey = 'server.name';
  static const String serverResolvedBaseUrlKey = 'server.resolvedBaseUrl';

  /// The install id a request is meant for, and on a refusal the one the
  /// server has (`INSTANCE_ID_HEADER` in `server/instance.ts`).
  static const String instanceIdHeader = 'x-mytv-instance-id';
  static const Duration _negotiationTimeout = Duration(seconds: 5);

  /// What the last negotiation found, until [forget].
  _ReachedServer? _reached;
  Future<Map<String, Object?>>? _negotiating;
  String? _negotiatingUrl;

  Future<ClientAppConfig> stableConfig() {
    return database.getClientConfig();
  }

  Future<ClientAppConfig> requestConfig({String? transientBaseUrl}) async {
    final config = await stableConfig();
    if (transientBaseUrl != null && transientBaseUrl.isNotEmpty) {
      return config.copyWith(serverBaseUrl: transientBaseUrl);
    }

    final resolvedBaseUrl = await database.getSetting(serverResolvedBaseUrlKey);
    if (resolvedBaseUrl != null && resolvedBaseUrl.isNotEmpty) {
      return config.copyWith(serverBaseUrl: resolvedBaseUrl);
    }

    if (config.serverBaseUrl.isEmpty) {
      return config.copyWith(
        serverBaseUrl: ClientAppConfig.defaults.serverBaseUrl,
      );
    }

    return config;
  }

  /// A client for the server at the address, once it is settled as the one
  /// this device knows; the opening negotiation runs first when it has not
  /// yet for this address. Throws [ServerIdentityMismatchException] for a
  /// different server, which callers treat as not connected, so nothing
  /// reaches it before the user agrees to switch. A device that knows no
  /// server yet takes whichever answers; loading the session remembers it.
  ///
  /// Settled means only that the address answered as this server when last
  /// asked, and a full Replace changes a server's id while devices stay
  /// connected, so the client's requests name the server they are meant
  /// for and the server refuses one meant for another (see
  /// [ServerClient]). Anything that finds the server unreachable calls
  /// [forget], so the next request negotiates again.
  Future<ServerClient> settledClient() async {
    final baseUrl = (await requestConfig()).serverBaseUrl;
    final expected = await expectedInstanceId() ?? '';
    final client = _clientFor(baseUrl, expected, notify: true);
    if (expected.isEmpty) return client;
    final reached = _reached;
    if (reached != null &&
        reached.baseUrl == baseUrl &&
        reached.isServer(expected)) {
      return client;
    }
    try {
      await negotiate(baseUrl);
    } on ServerIdentityMismatchException catch (error) {
      _serverChanged(error);
      rethrow;
    }
    return client;
  }

  /// A client whose requests are meant for [instanceId] at [baseUrl]. A
  /// refusal drops what the last negotiation found and, when [notify],
  /// tells [onServerChanged].
  ServerClient _clientFor(
    String baseUrl,
    String instanceId, {
    required bool notify,
  }) => ServerClient._(
    baseUrl,
    _InstanceCheckingClient(
      _httpClient,
      instanceId,
      onRefused: (error) {
        forget();
        if (notify) _serverChanged(error);
      },
      onProtocolRefused: (error) {
        forget();
        protocolMismatch.value = error.mismatch;
      },
    ),
  );

  void _serverChanged(ServerIdentityMismatchException error) {
    onServerChanged?.call(
      ServerIdentityChange(
        instanceId: error.actualInstanceId,
        serverName: error.serverName,
      ),
    );
  }

  /// The opening negotiation with the server at [baseUrl]: reads its
  /// `/api/config`, records which server answered, and returns the config
  /// with a client for that server. Throws
  /// [ServerIdentityMismatchException] when it is not the server this
  /// device knows, unless [allowIdentityChange] (the user chose to switch).
  /// Remembering a new server is left to the caller, which stores what
  /// goes with it first; until then the new server is not settled, and
  /// only the returned client reaches it.
  Future<Negotiation> negotiate(
    String baseUrl, {
    bool allowIdentityChange = false,
  }) async {
    // Concurrent requests for the same address share one negotiation.
    var negotiating = _negotiatingUrl == baseUrl ? _negotiating : null;
    if (negotiating == null) {
      final started = _fetchConfig(baseUrl);
      negotiating = started;
      _negotiating = started;
      _negotiatingUrl = baseUrl;
      unawaited(
        started.then<void>((_) {}, onError: (_) {}).whenComplete(() {
          if (identical(_negotiating, started)) {
            _negotiating = null;
            _negotiatingUrl = null;
          }
        }),
      );
    }
    final config = await negotiating;
    // The protocol before anything else the config says: a server that
    // speaks another one is not connected to at all. One from before the
    // protocol existed gives none and counts as older.
    final protocol = config['protocol'];
    if (protocol != ApiProtocol.version) {
      forget();
      final error = ProtocolMismatchException(
        protocol is int && protocol > ApiProtocol.version
            ? ProtocolMismatch.clientOlder
            : ProtocolMismatch.serverOlder,
      );
      protocolMismatch.value = error.mismatch;
      throw error;
    }
    protocolMismatch.value = null;
    final instanceId = (config['instanceId'] as String?) ?? '';
    final serverName = (config['serverName'] as String?)?.trim();
    final expected = await expectedInstanceId();
    if (!allowIdentityChange &&
        expected != null &&
        expected.isNotEmpty &&
        !_ReachedServer.matches(instanceId, expected)) {
      throw ServerIdentityMismatchException(
        expectedInstanceId: expected,
        actualInstanceId: instanceId,
        serverName: serverName == null || serverName.isEmpty
            ? 'MyTV'
            : serverName,
      );
    }
    return Negotiation(
      config: config,
      client: _clientFor(baseUrl, instanceId, notify: false),
    );
  }

  Future<Map<String, Object?>> _fetchConfig(String baseUrl) async {
    final normalizedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final response = await _httpClient
        .get(
          Uri.parse('$normalizedBase/api/config'),
          headers: _authState().requestHeaders,
        )
        .timeout(_negotiationTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SessionBootstrapException(
        'Request failed for /api/config: ${response.statusCode} ${response.reasonPhrase}',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw SessionBootstrapException('Invalid JSON shape from /api/config');
    }
    final config = decoded.cast<String, Object?>();
    _reached = _ReachedServer(
      baseUrl: baseUrl,
      instanceId: (config['instanceId'] as String?) ?? '',
    );
    return config;
  }

  /// Drops what the last negotiation found, so the next request negotiates
  /// again. For when the server proved unreachable, or the app comes back
  /// to the foreground: a different server may answer at the address now.
  void forget() {
    _reached = null;
  }

  Future<void> saveStableConfig(ClientAppConfig config) async {
    final previousConfig = await stableConfig();
    await database.saveClientConfig(config);
    if (previousConfig.serverBaseUrl != config.serverBaseUrl) {
      await clearResolvedBaseUrl();
    }
  }

  Future<void> rememberResolvedBaseUrl(String baseUrl) async {
    if (baseUrl.isEmpty) return;
    await database.setSetting(key: serverResolvedBaseUrlKey, value: baseUrl);
  }

  Future<void> clearResolvedBaseUrl() async {
    await database.setSetting(key: serverResolvedBaseUrlKey, value: '');
  }

  Future<void> rememberServerIdentity({
    required String instanceId,
    required String serverName,
  }) async {
    if (instanceId.isEmpty) return;
    await database.setSetting(key: serverInstanceIdKey, value: instanceId);
    await database.setSetting(key: serverNameKey, value: serverName);
  }

  Future<String?> expectedInstanceId() {
    return database.getSetting(serverInstanceIdKey);
  }

  Future<DiscoveredServer?> rediscoverExpectedServer({
    required Duration timeout,
  }) async {
    final expectedInstanceId = await this.expectedInstanceId();
    if (expectedInstanceId == null || expectedInstanceId.isEmpty) {
      return null;
    }

    final servers = await discoveryService.discover(timeout: timeout);
    for (final server in servers) {
      if (server.instanceId == expectedInstanceId) {
        return server;
      }
    }
    return null;
  }
}

/// Where to send requests, and the install id they are meant for (empty
/// before this device knows a server).
/// What [ServerConnectionService.negotiate] found: the server's
/// `/api/config`, and a client for that server.
class Negotiation {
  const Negotiation({required this.config, required this.client});

  final Map<String, Object?> config;
  final ServerClient client;
}

/// The only way to make a request to the server: an address, and an HTTP
/// client whose requests name the install id they are meant for in
/// [ServerConnectionService.instanceIdHeader]. The server refuses one meant
/// for another server (`refuseOtherServer` in `server/instance.ts`), and
/// the client turns the refusal into a [ServerIdentityMismatchException].
/// Only [ServerConnectionService] makes one, for a server it has settled
/// or just negotiated with, which is what keeps every request behind the
/// gate. The HTTP client is the service's, so it is never closed here.
class ServerClient {
  ServerClient._(this.baseUrl, this.httpClient);

  /// A client for a test's fake server, with no install id.
  @visibleForTesting
  ServerClient.forTesting(this.baseUrl, this.httpClient);

  final String baseUrl;
  final http.Client httpClient;

  Uri uri(String path) {
    final normalizedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$normalizedBase$path');
  }
}

class _InstanceCheckingClient extends http.BaseClient {
  _InstanceCheckingClient(
    this._inner,
    this._instanceId, {
    this.onRefused,
    this.onProtocolRefused,
  });

  final http.Client _inner;
  final String _instanceId;
  final void Function(ServerIdentityMismatchException error)? onRefused;
  final void Function(ProtocolMismatchException error)? onProtocolRefused;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    const header = ServerConnectionService.instanceIdHeader;
    if (_instanceId.isNotEmpty) request.headers[header] = _instanceId;
    request.headers[ApiProtocol.header] = '${ApiProtocol.version}';
    final response = await _inner.send(request);
    // The server's protocol refusal (`refuseOtherProtocol` in
    // server/protocol.ts) names its own version. It is an exception rather
    // than an answer, so no caller reads it as a refusal of the request
    // itself, such as a profile the server won't add.
    final served = response.headers[ApiProtocol.header];
    if (response.statusCode == 409 &&
        served != null &&
        served != '${ApiProtocol.version}') {
      await response.stream.drain<void>();
      final error = ProtocolMismatchException(
        (int.tryParse(served) ?? 0) > ApiProtocol.version
            ? ProtocolMismatch.clientOlder
            : ProtocolMismatch.serverOlder,
      );
      onProtocolRefused?.call(error);
      throw error;
    }
    final answeredAs = response.headers[header];
    if (response.statusCode != 409 ||
        answeredAs == null ||
        _instanceId.isEmpty ||
        answeredAs == _instanceId) {
      return response;
    }
    final body = await http.Response.fromStream(response);
    var serverName = 'MyTV';
    try {
      final decoded = jsonDecode(body.body);
      final name = decoded is Map ? decoded['serverName'] : null;
      if (name is String && name.trim().isNotEmpty) serverName = name.trim();
    } on FormatException {
      // The name is only for the switch question.
    }
    final error = ServerIdentityMismatchException(
      expectedInstanceId: _instanceId,
      actualInstanceId: answeredAs,
      serverName: serverName,
    );
    onRefused?.call(error);
    throw error;
  }

  /// The inner client is the service's, shared by every [ServerClient].
  @override
  void close() {}
}

class _ReachedServer {
  const _ReachedServer({required this.baseUrl, required this.instanceId});

  final String baseUrl;
  final String instanceId;

  bool isServer(String expected) => matches(instanceId, expected);

  /// A server that gives no install id cannot be told apart, so it counts
  /// as the expected one.
  static bool matches(String reached, String expected) =>
      reached.isEmpty || reached == expected;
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

/// Which side is older when the server speaks another API protocol.
enum ProtocolMismatch { clientOlder, serverOlder }

/// The server speaks another API protocol (`ApiProtocol`), so it refused
/// the request or was not connected to. Nothing was done on the server.
class ProtocolMismatchException extends SessionBootstrapException {
  ProtocolMismatchException(this.mismatch)
    : super(
        mismatch == ProtocolMismatch.clientOlder
            ? SharedMessages.protocolClientOlder
            : SharedMessages.protocolServerOlder,
      );

  final ProtocolMismatch mismatch;
}
