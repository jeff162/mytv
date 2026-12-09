// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';

/// Why the active profile has no copy on a server, which decides what the
/// storage page asks the user to do.
enum UnsyncedReason {
  /// No household server is set up on this device.
  noServer,

  /// The profile is private, so it is kept on this device and not sent to
  /// the server.
  privateProfile,

  /// The profile joins the server the next time this device reaches it,
  /// and has no copy there until then.
  waitingToJoin,

  /// The profile was on the server, but this device kept its own copy
  /// after a reset and stopped syncing it.
  keptOnDevice,
}

/// Explains why a web build's data could be lost: the browser would not
/// promise to keep its storage, and the active profile does not sync, so
/// nothing else holds a copy. Opened from the note Settings shows in that
/// case only, because a profile that syncs loses nothing it cannot load
/// again from the server.
class StorageRiskPage extends StatelessWidget {
  const StorageRiskPage({
    super.key,
    required this.profileName,
    required this.reason,
    required this.installedApp,
  });

  final String profileName;
  final UnsyncedReason reason;

  /// Whether MyTV was opened as an installed app rather than in a browser
  /// tab. A tab is told that installing may get the storage kept.
  final bool installedApp;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final howToSync = switch (reason) {
      UnsyncedReason.noServer =>
        'Set up a household server and connect this device to it in Local '
            'Configuration.',
      UnsyncedReason.privateProfile =>
        '$profileName is device-only, so its data is not on the server. To '
            'change this, tap the profile circle at the top of a page, edit '
            '$profileName, choose Sync with server, and save.',
      UnsyncedReason.waitingToJoin =>
        '$profileName will be copied to the server the next time this '
            "device reaches it. Until then its data isn't on the server.",
      UnsyncedReason.keptOnDevice =>
        'This device stopped syncing $profileName after the server copy was '
            'reset. Use the bar at the top of the page to load it from the '
            'server again.',
    };
    final whatChangesIt = installedApp
        ? 'There is no setting that changes this.'
        : 'Adding MyTV to the Home Screen (or installing it, on a computer) '
              'and opening it from there may change this.';
    return UtilityPage(
      title: 'Keeping Your Data',
      subtitle: 'Why this device could lose it',
      // Each section ends with its description's own bottom gap.
      spacing: 16,
      children: [
        UtilitySection(
          icon: Icons.warning_amber_rounded,
          iconBackground: palette.warning.background,
          iconColor: palette.warning.foreground,
          title: 'Your profile is local to this device',
          description:
              "$profileName's data is stored in browser storage. The "
              'browser decides how long to keep it, and can clear it without '
              'asking. This is most likely to occur when the device is low on '
              "space and MyTV hasn't been opened for a while. The browser "
              'refused a request to mark the storage to be kept. $whatChangesIt',
          children: const [],
        ),
        UtilitySection(
          icon: Icons.sync,
          title: 'Sync with the household server',
          description:
              'The profile can be managed from a laptop and '
              'the server acts as a backup.\n\n'
              '$howToSync',
          children: const [],
        ),
        UtilitySection(
          icon: Icons.ios_share,
          title: 'Export a backup file now and then',
          description:
              'Manage Data->Export Data stores a full backup '
              'outside of browser storage.',
          children: const [],
        ),
      ],
    );
  }
}
