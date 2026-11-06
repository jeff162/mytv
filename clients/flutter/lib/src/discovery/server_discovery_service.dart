// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:multicast_dns/multicast_dns.dart';

class DiscoveredServer {
  const DiscoveredServer({
    required this.id,
    required this.serverName,
    required this.instanceId,
    required this.host,
    required this.port,
    this.address,
    this.mdnsName,
  });

  final String id;
  final String serverName;
  final String? instanceId;
  final String host;
  final int port;
  final InternetAddress? address;
  final String? mdnsName;

  String get baseUrl {
    return 'http://${_trimTrailingDot(host)}:$port';
  }

  String get resolvedBaseUrl {
    final resolvedHost = address?.address ?? _trimTrailingDot(host);
    return 'http://$resolvedHost:$port';
  }

  String get displayHost {
    final resolved = address?.address;
    if (resolved == null || resolved.isEmpty) return _trimTrailingDot(host);
    return '$resolved (${_trimTrailingDot(host)})';
  }

  static String _trimTrailingDot(String value) {
    return value.endsWith('.') ? value.substring(0, value.length - 1) : value;
  }
}

class ServerDiscoveryService {
  const ServerDiscoveryService({this.client});

  static const String serviceType = '_mytv._tcp.local';
  final MDnsClient? client;

  /// Browsers cannot send multicast DNS queries. The web build does not need
  /// them: it is served by the household server, so it already knows it.
  static bool get supported => !kIsWeb;

  Future<List<DiscoveredServer>> discover({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!supported) return const [];
    final client = this.client ?? MDnsClient();
    final ownsClient = this.client == null;
    final servers = <String, DiscoveredServer>{};

    try {
      await client.start();
      final deadline = DateTime.now().add(timeout);
      await for (final ptr
          in client
              .lookup<PtrResourceRecord>(
                ResourceRecordQuery.serverPointer(serviceType),
              )
              .timeout(timeout, onTimeout: (sink) => sink.close())) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) break;

        final server = await _resolveService(client, ptr.domainName, remaining);
        if (server != null) {
          servers[server.id] = server;
        }
      }
    } on Object {
      return servers.values.toList()
        ..sort((a, b) => a.serverName.compareTo(b.serverName));
    } finally {
      if (ownsClient) {
        client.stop();
      }
    }

    return servers.values.toList()
      ..sort((a, b) => a.serverName.compareTo(b.serverName));
  }

  Future<DiscoveredServer?> _resolveService(
    MDnsClient client,
    String serviceName,
    Duration timeout,
  ) async {
    SrvResourceRecord? srv;

    await for (final record
        in client
            .lookup<SrvResourceRecord>(ResourceRecordQuery.service(serviceName))
            .timeout(timeout, onTimeout: (sink) => sink.close())) {
      srv = record;
      break;
    }

    if (srv == null) return null;
    final txt = await _resolveText(client, serviceName, timeout);
    final txtValues = _parseTxt(txt);
    final advertisedApp = txtValues['app'];
    if (advertisedApp != null && advertisedApp != 'mytv') return null;

    final address = await _resolveAddress(client, srv.target, timeout);
    final serverName = _nonEmpty(txtValues['serverName']) ?? serviceName;
    final instanceId = _nonEmpty(txtValues['instanceId']);
    final mdnsName = _nonEmpty(txtValues['mdnsName']);
    final host = DiscoveredServer._trimTrailingDot(srv.target);
    final id = instanceId ?? '$host:${srv.port}';

    return DiscoveredServer(
      id: id,
      serverName: serverName,
      instanceId: instanceId,
      host: host,
      port: srv.port,
      address: address,
      mdnsName: mdnsName,
    );
  }

  Future<TxtResourceRecord?> _resolveText(
    MDnsClient client,
    String serviceName,
    Duration timeout,
  ) async {
    await for (final record
        in client
            .lookup<TxtResourceRecord>(ResourceRecordQuery.text(serviceName))
            .timeout(timeout, onTimeout: (sink) => sink.close())) {
      return record;
    }
    return null;
  }

  Future<InternetAddress?> _resolveAddress(
    MDnsClient client,
    String host,
    Duration timeout,
  ) async {
    await for (final record
        in client
            .lookup<IPAddressResourceRecord>(
              ResourceRecordQuery.addressIPv4(host),
            )
            .timeout(timeout, onTimeout: (sink) => sink.close())) {
      return record.address;
    }
    return null;
  }

  Map<String, String> _parseTxt(TxtResourceRecord? txt) {
    if (txt == null) return const {};

    return {
      for (final value in txt.text.split('\n'))
        if (value.contains('='))
          value.substring(0, value.indexOf('=')): value.substring(
            value.indexOf('=') + 1,
          ),
    };
  }

  String? _nonEmpty(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
