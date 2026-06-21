import 'dart:convert';

import 'package:http/http.dart' as http;

import 'sync_types.dart';

class SyncClient {
  SyncClient({
    required this.baseUrl,
    required this.deviceId,
    required this.authTokenProvider,
    http.Client? httpClient,
  }) : _httpClient = httpClient ?? http.Client();

  final String baseUrl;
  final String deviceId;
  final Future<String?> Function() authTokenProvider;
  final http.Client _httpClient;

  Future<Map<String, String>> _headers() async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    final token = await authTokenProvider();
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final normalizedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$normalizedBase$path').replace(queryParameters: query);
  }

  Future<void> registerDevice({required String name}) async {
    final response = await _httpClient.post(
      _uri('/api/sync/devices'),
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

  Future<void> updateCursor({required int cursor}) async {
    final response = await _httpClient.patch(
      _uri('/api/sync/devices/$deviceId/cursor'),
      headers: await _headers(),
      body: jsonEncode({'cursor': cursor}),
    );
    _expectSuccess(response);
  }

  Future<void> pushOperations({required List<SyncOperation> operations, String? deviceName}) async {
    final response = await _httpClient.post(
      _uri('/api/sync/push'),
      headers: await _headers(),
      body: jsonEncode({
        'deviceId': deviceId,
        'deviceName': deviceName,
        'operations': operations.map((operation) => operation.toJson()).toList(),
      }),
    );
    _expectSuccess(response);
  }

  Future<PullSyncResponse> pullOperations({
    int since = 0,
    String? excludeDeviceId,
    int? limit,
    bool useDeviceCursor = true,
  }) async {
    final query = <String, String>{
      'since': '$since',
    };
    if (useDeviceCursor) query['deviceId'] = deviceId;
    if (excludeDeviceId != null && excludeDeviceId.isNotEmpty) {
      query['excludeDeviceId'] = excludeDeviceId;
    }
    if (limit != null) query['limit'] = '$limit';

    final response = await _httpClient.get(
      _uri('/api/sync/pull', query),
      headers: await _headers(),
    );
    final payload = _expectSuccess(response);
    return PullSyncResponse.fromJson(payload);
  }

  Map<String, Object?> _expectSuccess(http.Response response) {
    final decoded = (jsonDecode(response.body) as Map).cast<String, Object?>();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded['error'] as String? ?? response.reasonPhrase ?? 'Request failed';
      throw SyncClientException(message, response.statusCode);
    }
    return decoded;
  }

  void dispose() {
    _httpClient.close();
  }
}

class SyncClientException implements Exception {
  SyncClientException(this.message, this.statusCode);

  final String message;
  final int statusCode;

  @override
  String toString() => 'SyncClientException($statusCode): $message';
}
