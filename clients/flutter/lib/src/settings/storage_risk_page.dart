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
  });

  final String profileName;
  final UnsyncedReason reason;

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
            '$profileName, turn off Device only, and save.',
      UnsyncedReason.waitingToJoin =>
        '$profileName will be copied to the server the next time this '
            "device reaches it. Until then its data isn't on the server.",
      UnsyncedReason.keptOnDevice =>
        'This device stopped syncing $profileName after the server copy was '
            'reset. Use the bar at the top of the page to load it from the '
            'server again.',
    };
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
          title: 'Your data is only on this device',
          description:
              "MyTV keeps $profileName's shows, sources and friends in this "
              "browser's storage. The browser decides how long to keep it, "
              'and can clear it without asking, most likely when the device '
              "is low on space and MyTV hasn't been opened for a while. "
              'Removing MyTV from the Home Screen clears it too.\n\n'
              'MyTV asked the browser to always keep its storage, and the '
              'browser said no. There is no setting that changes this.',
          children: const [],
        ),
        UtilitySection(
          icon: Icons.sync,
          title: 'Sync with your household server',
          description:
              'A profile that syncs has a copy on the server. If this device '
              'loses its data, everything comes back when you load the '
              'profile again. This is the only real protection, and why '
              'MyTV in a browser is meant to be used with a server.\n\n'
              '$howToSync',
          children: const [],
        ),
        UtilitySection(
          icon: Icons.ios_share,
          title: 'Or export a backup now and then',
          description:
              'Export Data in Manage Data saves a file you can import if '
              'this device loses its data. Anything changed after the export '
              "isn't in it.",
          children: const [],
        ),
      ],
    );
  }
}
