// ignore_for_file: avoid_print

import 'package:mytv_flutter/src/discovery/server_discovery_service.dart';

Future<void> main() async {
  final servers = await const ServerDiscoveryService().discover();
  if (servers.isEmpty) {
    print('No MyTV servers discovered.');
    return;
  }

  for (final server in servers) {
    print('${server.serverName} -> ${server.baseUrl}');
    print('  resolvedBaseUrl: ${server.resolvedBaseUrl}');
    print('  host: ${server.host}:${server.port}');
    print('  displayHost: ${server.displayHost}');
    print('  instanceId: ${server.instanceId ?? '(missing)'}');
    print('  mdnsName: ${server.mdnsName ?? '(missing)'}');
  }
}
