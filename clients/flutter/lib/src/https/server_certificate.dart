// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../server/server_connection_service.dart';

/// What `GET /api/https` (server/routes/https.ts) says about the household
/// server's HTTPS: its Caddy's certificate, and the web build's HTTPS address,
/// which Settings shows as a QR code for setting up another device, with
/// which MyTV the server is.
@immutable
class ServerHttps {
  const ServerHttps({
    this.certificate,
    this.flutterWebAddress,
    this.serverBuild,
  });

  /// Null when the server's Caddy has no certificate authority (the Tailscale
  /// setup, or no Caddy).
  final ServerCertificate? certificate;

  /// Null when Caddy serves the web build at no HTTPS address.
  final String? flutterWebAddress;

  /// Which MyTV the server is, as its log's first line says ("MyTV 0.6.0,
  /// build e96440b"), or null when not given.
  final String? serverBuild;

  /// What the server says through [client], or null when it cannot be reached
  /// or the answer is not that shape.
  static Future<ServerHttps?> fetch(ServerClient client) async {
    try {
      final response = await client.httpClient
          .get(client.uri('/api/https'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      return parse(
        jsonDecode(response.body),
        downloadUrl: client.uri('/api/https/caddy-root-certificate'),
      );
    } catch (error) {
      debugPrint('Reading the server\'s HTTPS failed: $error');
      return null;
    }
  }

  /// Null unless [json] is the answer of `GET /api/https`.
  @visibleForTesting
  static ServerHttps? parse(Object? json, {required Uri downloadUrl}) {
    if (json is! Map) return null;
    final address = json['flutterWebAddress'];
    final build = json['serverBuild'];
    return ServerHttps(
      certificate: ServerCertificate.parse(
        json['certificate'],
        downloadUrl: downloadUrl,
      ),
      flutterWebAddress: address is String && address.isNotEmpty
          ? address
          : null,
      serverBuild: build is String && build.isNotEmpty ? build : null,
    );
  }
}

/// The root certificate of the Caddy serving the household server's HTTPS
/// address, which each device installs and trusts before it installs the web
/// build from that address. The server reads it from Caddy (`GET /api/https`,
/// server/routes/https.ts).
@immutable
class ServerCertificate {
  const ServerCertificate({
    required this.name,
    required this.sha256,
    required this.sha1,
    required this.expires,
    required this.downloadUrl,
    this.changed = false,
  });

  /// The name devices list it under.
  final String name;
  final String sha256;
  final String sha1;
  final DateTime expires;
  final Uri downloadUrl;

  /// Whether it differs from the certificate devices were given before
  /// (server/caddyRootChange.ts), until that is dismissed on the server.
  final bool changed;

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
      changed: certificate['changed'] == true,
    );
  }
}
