// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

/// Shown above every tab while the active profile's copy on this device was
/// kept apart after a reset, so its changes are not reaching the server.
/// Being offline needs no bar on a device that works without a server; a
/// connected server shows as a dot on the profile button instead.
class NotSyncingBanner extends StatelessWidget {
  const NotSyncingBanner({super.key, required this.onTap});

  final VoidCallback onTap;
  static const double height = 32;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          height: height,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Text(
            "This profile isn't syncing · Tap to reload",
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ),
    );
  }
}
