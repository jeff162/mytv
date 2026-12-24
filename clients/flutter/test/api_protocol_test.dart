import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/generated/protocol.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/server/server_connection_service.dart';

import 'support/test_database.dart';

// The API protocol is an exact match (docs/architecture.md, API protocol): every
// request names this copy's version, and the server refuses one that names
// another or none. These cover the Flutter side; server/tests/protocol.test.ts
// covers the server's.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const baseUrl = 'http://mytv.local:3000';
  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  setUp(() async {
    await database.resetAllData();
  });

  http.Response config({Object? protocol = ApiProtocol.version}) =>
      http.Response(
        jsonEncode({
          'instanceId': 'server-1',
          'serverName': 'Den',
          'protocol': ?protocol,
        }),
        200,
      );

  http.Response refusal(int serverProtocol) => http.Response(
    jsonEncode({'error': 'refused', 'protocolMismatch': true}),
    409,
    headers: {ApiProtocol.header: '$serverProtocol'},
  );

  test('every request names this copy\'s protocol', () async {
    final seen = <String?>[];
    final connection = ServerConnectionService(
      database: database,
      httpClient: MockClient((request) async {
        if (request.url.path == '/api/config') return config();
        seen.add(request.headers[ApiProtocol.header]);
        return http.Response('[]', 200);
      }),
    );

    final negotiation = await connection.negotiate(baseUrl);
    final client = negotiation.client;
    await client.httpClient.get(client.uri('/api/profiles'));

    expect(seen, ['${ApiProtocol.version}']);
    expect(connection.protocolMismatch.value, isNull);
  });

  group('a server that speaks another protocol is not connected to', () {
    Future<ProtocolMismatch?> negotiateWith(http.Response answer) async {
      final connection = ServerConnectionService(
        database: database,
        httpClient: MockClient((_) async => answer),
      );
      await expectLater(
        connection.negotiate(baseUrl),
        throwsA(isA<ProtocolMismatchException>()),
      );
      return connection.protocolMismatch.value;
    }

    test('a newer server asks for this copy to be updated', () async {
      expect(
        await negotiateWith(config(protocol: ApiProtocol.version + 1)),
        ProtocolMismatch.clientOlder,
      );
    });

    test('an older server asks for the server to be updated', () async {
      expect(
        await negotiateWith(config(protocol: ApiProtocol.version - 1)),
        ProtocolMismatch.serverOlder,
      );
    });

    test('a server from before the protocol counts as older', () async {
      expect(
        await negotiateWith(config(protocol: null)),
        ProtocolMismatch.serverOlder,
      );
    });
  });

  group('a refused request', () {
    late int serverProtocol;
    late ServerConnectionService connection;

    setUp(() {
      serverProtocol = ApiProtocol.version;
      connection = ServerConnectionService(
        database: database,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/config') return config();
          return refusal(serverProtocol);
        }),
      );
    });

    Future<void> requestAfterServerMovesTo(int protocol) async {
      final client = (await connection.negotiate(baseUrl)).client;
      serverProtocol = protocol;
      await expectLater(
        client.httpClient.get(client.uri('/api/profiles')),
        throwsA(isA<ProtocolMismatchException>()),
      );
    }

    test('by a newer server says this copy needs updating', () async {
      await requestAfterServerMovesTo(ApiProtocol.version + 1);
      expect(connection.protocolMismatch.value, ProtocolMismatch.clientOlder);
    });

    test('by an older server says the server needs updating', () async {
      await requestAfterServerMovesTo(ApiProtocol.version - 1);
      expect(connection.protocolMismatch.value, ProtocolMismatch.serverOlder);
    });

    test('clears once a negotiation finds the protocols match', () async {
      await requestAfterServerMovesTo(ApiProtocol.version + 1);
      serverProtocol = ApiProtocol.version;
      await connection.negotiate(baseUrl);
      expect(connection.protocolMismatch.value, isNull);
    });
  });

  test('a 409 that names this protocol is the request\'s own answer', () async {
    final connection = ServerConnectionService(
      database: database,
      httpClient: MockClient((request) async {
        if (request.url.path == '/api/config') return config();
        return refusal(ApiProtocol.version);
      }),
    );
    final client = (await connection.negotiate(baseUrl)).client;

    final response = await client.httpClient.get(client.uri('/api/profiles'));

    expect(response.statusCode, 409);
    expect(connection.protocolMismatch.value, isNull);
  });
}
