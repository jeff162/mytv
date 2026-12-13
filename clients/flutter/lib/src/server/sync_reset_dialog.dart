// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';

/// What the sync reset prompt is asking about.
enum SyncResetPrompt {
  /// The profile was restored or wiped on the server.
  profileRestored,

  /// The household source list was restored or cleared on the server.
  householdSourcesRestored,

  /// The device was away too long for the server to take its changes.
  deviceAway,

  /// The user kept this device's copy after a reset, and is offered the
  /// server's copy again.
  keptOnDevice,

  /// The saved address answered as a different server: offers to switch to
  /// it. [SyncResetChoice.server] switches, [SyncResetChoice.device] stays
  /// offline.
  serverChanged,
}

/// The user's answer: the server's copy, or this device's.
enum SyncResetChoice { server, device }

/// Asks whether to take the server's copy or keep this device's after a
/// reset (see `docs/architecture.md`, _Restores and wipes reach devices_).
/// It closes only from its buttons, because syncing on with neither choice
/// would put this device's old copy on top of the server's.
///
/// [onChoose] carries out the choice and returns whether it worked; on
/// failure the prompt stays open to try again. [unsyncedChanges] is how
/// many changes on this device the server's copy would replace.
Future<void> showSyncResetDialog({
  required BuildContext context,
  required SyncResetPrompt prompt,
  required String serverName,
  required int unsyncedChanges,
  required Future<bool> Function(SyncResetChoice choice) onChoose,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black54,
    builder: (context) => _SyncResetDialog(
      prompt: prompt,
      serverName: serverName,
      unsyncedChanges: unsyncedChanges,
      onChoose: onChoose,
    ),
  );
}

class _SyncResetDialog extends StatefulWidget {
  const _SyncResetDialog({
    required this.prompt,
    required this.serverName,
    required this.unsyncedChanges,
    required this.onChoose,
  });

  final SyncResetPrompt prompt;
  final String serverName;
  final int unsyncedChanges;
  final Future<bool> Function(SyncResetChoice choice) onChoose;

  @override
  State<_SyncResetDialog> createState() => _SyncResetDialogState();
}

class _SyncResetDialogState extends State<_SyncResetDialog> {
  SyncResetChoice? _busy;

  Future<void> _choose(SyncResetChoice choice) async {
    setState(() => _busy = choice);
    final done = await widget.onChoose(choice);
    if (!mounted) return;
    if (done) {
      Navigator.of(context).pop();
    } else {
      setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final server = widget.serverName.isEmpty ? 'the server' : widget.serverName;
    final changes = widget.unsyncedChanges;
    final changesText = '$changes ${changes == 1 ? 'change' : 'changes'}';
    // A null deviceLabel offers only the server's copy.
    final (title, body, deviceLabel, serverLabel) = switch (widget.prompt) {
      SyncResetPrompt.profileRestored => (
        'This profile was replaced on $server',
        'Its data on $server was restored from a backup or deleted, so this '
            "device's copy no longer matches. Reload it from $server, or keep "
            "this device's copy and stop syncing this profile here.",
        "Keep this device's copy",
        'Reload from server',
      ),
      SyncResetPrompt.deviceAway => (
        'This device was away too long',
        '$server no longer has the changes this device missed, so it '
            "can't take this device's changes either. Reload the profile from "
            "$server, or keep this device's copy and stop syncing this "
            'profile here.',
        "Keep this device's copy",
        'Reload from server',
      ),
      // The household list is shared, so this device's copy cannot be kept
      // apart from it: leaving Household Sources keeps the profile's own.
      SyncResetPrompt.householdSourcesRestored => (
        'Household sources were replaced on $server',
        'The household source list on $server was restored from a backup or '
            'deleted, so this device\'s copy no longer matches. Reload it '
            'from $server to keep syncing it.',
        null,
        'Reload shared list',
      ),
      SyncResetPrompt.serverChanged => (
        'This address now reaches a different server',
        "$server isn't the MyTV server this device last synced with. That "
            "happens when it was restored from another system's backup, or "
            'when the address now points to another server. Switch to it, or '
            "stay offline with this device's data. Switching keeps the "
            'profiles this device used: one the new server also has asks '
            'whether to reload it, and the rest stay on this device only.',
        'Stay offline',
        'Switch to this server',
      ),
      SyncResetPrompt.keptOnDevice => (
        "This profile isn't syncing here",
        "This device's copy was kept after the profile was replaced on "
            '$server. Reload it from $server to sync it again.',
        'Not now',
        'Reload from server',
      ),
    };
    final loss = changes == 0
        ? null
        : widget.prompt == SyncResetPrompt.householdSourcesRestored
        ? 'Reloading drops $changesText to sources on this device that '
              "haven't synced."
        : "Reloading drops $changesText on this device that haven't synced.";
    final busy = _busy != null;

    final palette = MyTvPalette.of(context);
    final bodyStyle = TextStyle(
      fontSize: 14,
      height: 1.625,
      color: palette.textSecondary,
    );
    return PopScope(
      canPop: false,
      child: WebDialogCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: palette.warning.background,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                Icons.sync_problem,
                size: 22,
                color: palette.warning.foreground,
              ),
            ),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w900,
                color: palette.text,
              ),
            ),
            const SizedBox(height: 12),
            Text(body, textAlign: TextAlign.center, style: bodyStyle),
            if (loss != null) ...[
              const SizedBox(height: 12),
              Text(
                loss,
                textAlign: TextAlign.center,
                style: bodyStyle.copyWith(
                  fontWeight: FontWeight.w700,
                  color: palette.textStrong,
                ),
              ),
            ],
            const SizedBox(height: 24),
            Row(
              spacing: 8,
              children: [
                if (deviceLabel != null)
                  Expanded(
                    child: DialogButton(
                      label: deviceLabel,
                      busy: _busy == SyncResetChoice.device,
                      onPressed: busy
                          ? null
                          : () => _choose(SyncResetChoice.device),
                    ),
                  ),
                Expanded(
                  child: DialogButton(
                    label: serverLabel,
                    primary: true,
                    busy: _busy == SyncResetChoice.server,
                    onPressed: busy
                        ? null
                        : () => _choose(SyncResetChoice.server),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
