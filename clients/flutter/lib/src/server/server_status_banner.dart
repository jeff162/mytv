// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

class ServerStatusBanner extends StatelessWidget {
  const ServerStatusBanner({
    super.key,
    required this.serverBaseUrl,
    required this.online,
  });

  final String serverBaseUrl;
  final bool online;
  static const double height = 32;

  @override
  Widget build(BuildContext context) {
    final configuredUrl = serverBaseUrl.trim();
    if (configuredUrl.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      width: double.infinity,
      height: height,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Text(
        '$configuredUrl (${online ? 'online' : 'offline'})',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}
