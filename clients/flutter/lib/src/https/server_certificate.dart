// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../server/server_connection_service.dart';

/// The root certificate of the Caddy serving the household server's HTTPS
/// address, which each device installs and trusts before it installs the web
/// build from that address (docs/backlog/https-setup.md). The server reads it
/// from Caddy (`GET /api/https`, server/routes/https.ts).
@immutable
class ServerCertificate {
  const ServerCertificate({
    required this.name,
    required this.sha256,
    required this.sha1,
    required this.expires,
    required this.downloadUrl,
  });

  /// The name devices list it under.
  final String name;
  final String sha256;
  final String sha1;
  final DateTime expires;
  final Uri downloadUrl;

  /// What `GET /api/https` says through [client], or null when the server's
  /// Caddy has no certificate authority (the Tailscale setup, or no Caddy),
  /// the server cannot be reached, or the answer is not that shape.
  static Future<ServerCertificate?> fetch(ServerClient client) async {
    try {
      final response = await client.httpClient
          .get(client.uri('/api/https'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      final json = jsonDecode(response.body);
      if (json is! Map) return null;
      return parse(
        json['certificate'],
        downloadUrl: client.uri('/api/https/caddy-root-certificate'),
      );
    } catch (error) {
      debugPrint('Reading the server certificate failed: $error');
      return null;
    }
  }

  /// Null unless [certificate] is the `certificate` of `GET /api/https`.
  @visibleForTesting
  static ServerCertificate? parse(
    Object? certificate, {
    required Uri downloadUrl,
  }) {
    if (certificate is! Map) return null;
    final name = certificate['name'];
    final sha256 = certificate['sha256'];
    final sha1 = certificate['sha1'];
    final expires = DateTime.tryParse('${certificate['expires']}');
    if (name is! String || sha256 is! String || sha1 is! String) return null;
    if (expires == null) return null;
    return ServerCertificate(
      name: name,
      sha256: sha256,
      sha1: sha1,
      expires: expires,
      downloadUrl: downloadUrl,
    );
  }
}
