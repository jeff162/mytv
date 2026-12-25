// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

/// Shown above every tab while sync needs the user: the active profile's
/// copy here was kept apart after a reset, or changes are held until the
/// user decides between them and changes made elsewhere. Being offline
/// needs no bar on a device that works without a server; a connected
/// server shows as a dot on the profile button instead.
///
/// It also offers a newer web build from the server and announces a new
/// MyTV release, the two notices that can be dismissed ([onDismiss]).
class SyncBanner extends StatelessWidget {
  const SyncBanner({
    super.key,
    required this.message,
    required this.onTap,
    this.onDismiss,
  });

  final String message;
  final VoidCallback onTap;
  final VoidCallback? onDismiss;
  static const double height = 32;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bar = Semantics(
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          height: height,
          alignment: Alignment.center,
          // Room on both sides for the close button, keeping the message
          // centred as the other notices are.
          padding: EdgeInsets.symmetric(
            horizontal: onDismiss == null ? 16 : 40,
            vertical: 8,
          ),
          color: theme.colorScheme.surfaceContainerHighest,
          child: Text(
            message,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
        ),
      ),
    );
    final dismiss = onDismiss;
    if (dismiss == null) return bar;
    return Stack(
      children: [
        bar,
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          child: IconButton(
            tooltip: 'Dismiss',
            onPressed: dismiss,
            icon: const Icon(Icons.close, size: 16),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 40),
          ),
        ),
      ],
    );
  }
}
