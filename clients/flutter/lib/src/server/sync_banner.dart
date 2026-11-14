// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

/// Shown above every tab while sync needs the user: the active profile's
/// copy here was kept apart after a reset, or changes are held until the
/// user decides between them and changes made elsewhere. Being offline
/// needs no bar on a device that works without a server; a connected
/// server shows as a dot on the profile button instead.
class SyncBanner extends StatelessWidget {
  const SyncBanner({super.key, required this.message, required this.onTap});

  final String message;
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
            message,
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
