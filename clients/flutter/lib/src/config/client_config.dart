// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

class ClientAppConfig {
  const ClientAppConfig({
    required this.serverBaseUrl,
    required this.useMdnsDiscovery,
  });

  final String serverBaseUrl;
  final bool useMdnsDiscovery;

  static const ClientAppConfig defaults = ClientAppConfig(
    serverBaseUrl: 'http://mytv.local:3000',
    useMdnsDiscovery: true,
  );

  ClientAppConfig copyWith({String? serverBaseUrl, bool? useMdnsDiscovery}) {
    return ClientAppConfig(
      serverBaseUrl: serverBaseUrl ?? this.serverBaseUrl,
      useMdnsDiscovery: useMdnsDiscovery ?? this.useMdnsDiscovery,
    );
  }
}
