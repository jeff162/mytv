// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

class ServerStatusBanner extends StatelessWidget {
  const ServerStatusBanner({
    super.key,
    required this.serverBaseUrl,
    required this.online,
    this.notSyncing = false,
    this.onTap,
  });

  final String serverBaseUrl;
  final bool online;

  /// The active profile's copy here was kept apart after a reset.
  final bool notSyncing;
  final VoidCallback? onTap;
  static const double height = 32;

  @override
  Widget build(BuildContext context) {
    final configuredUrl = serverBaseUrl.trim();
    if (configuredUrl.isEmpty) {
      return const SizedBox.shrink();
    }

    final status = online ? 'online' : 'offline';
    final banner = Container(
      width: double.infinity,
      height: height,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Text(
        notSyncing
            ? "$configuredUrl ($status) · This profile isn't syncing"
            : '$configuredUrl ($status)',
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
    if (onTap == null) return banner;
    return Semantics(
      button: true,
      child: GestureDetector(onTap: onTap, child: banner),
    );
  }
}
