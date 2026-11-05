// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';

/// What Export Data can produce, as the web's Export Options.
enum ExportChoice {
  /// This profile's shows, sources, settings and friends, built on this
  /// device.
  profile,

  /// This profile's shows only, built on this device.
  showsOnly,

  /// Every profile on the household server, downloaded from it.
  full,

  /// An encrypted share code of every show, for friends.
  recommendations,
}

/// The web's Manage Data page. Export and Merge & Update restore work on
/// this device; Replace and Import as Recommendations are not ported yet.
/// The Danger Zone clears this device rather than the web's Delete All My
/// Data, because a deletion on the server does not yet reach other devices.
class ManageDataPage extends StatelessWidget {
  const ManageDataPage({
    super.key,
    required this.exporting,
    required this.importing,
    required this.serverConnected,
    required this.isResettingDevice,
    required this.savingConfig,
    required this.onExport,
    required this.onImport,
    required this.onResetDeviceData,
  });

  final bool exporting;
  final bool importing;

  /// Full Server Backup needs the server.
  final bool serverConnected;
  final bool isResettingDevice;
  final bool savingConfig;

  /// [anchor] is where an iPad or Mac points the share sheet.
  final void Function(ExportChoice choice, BuildContext anchor) onExport;

  /// Picks a file and restores it; [anchor] is where its dialogs open.
  final void Function(BuildContext anchor) onImport;
  final VoidCallback onResetDeviceData;

  @override
  Widget build(BuildContext context) {
    return UtilityPage(
      title: 'Manage Data',
      subtitle: 'Import, export, or delete your data',
      children: [
        UtilitySection(
          icon: Icons.storage_outlined,
          title: 'Import & Export',
          description:
              "Save this profile's shows, sources, friends and settings to a file, or merge a backup into this profile. Both work on this device, offline too. A Full Server Backup of every profile is available while connected to your household server.",
          children: [
            Builder(
              builder: (anchor) => WideButton(
                icon: Icons.ios_share,
                label: 'Export Data',
                busy: exporting,
                onPressed: exporting
                    ? null
                    : () async {
                        final choice = await showExportOptionsDialog(
                          context: context,
                          serverConnected: serverConnected,
                        );
                        if (choice != null && anchor.mounted) {
                          onExport(choice, anchor);
                        }
                      },
              ),
            ),
            const SizedBox(height: 12),
            WideButton(
              icon: Icons.file_download_outlined,
              label: 'Import Data',
              busy: importing,
              onPressed: importing ? null : () => onImport(context),
            ),
          ],
        ),
        UtilitySection(
          icon: Icons.warning_amber_rounded,
          title: 'Danger Zone',
          titleColor: MyTvColors.red600,
          iconBackground: MyTvColors.red50,
          iconColor: MyTvColors.red600,
          description:
              'Clear everything this app keeps on this device: profiles, shows, sources, recommendations, friends, settings, the TMDB key, and changes not yet synced. Your household server is not affected.',
          children: [
            _ClearDeviceButton(
              busy: isResettingDevice,
              onConfirmed: (savingConfig || isResettingDevice)
                  ? null
                  : onResetDeviceData,
            ),
          ],
        ),
      ],
    );
  }
}

/// The web's red Delete All My Data button: the first tap asks, a second
/// within 3 s confirms.
class _ClearDeviceButton extends StatefulWidget {
  const _ClearDeviceButton({required this.busy, required this.onConfirmed});

  final bool busy;
  final VoidCallback? onConfirmed;

  @override
  State<_ClearDeviceButton> createState() => _ClearDeviceButtonState();
}

class _ClearDeviceButtonState extends State<_ClearDeviceButton> {
  bool _confirming = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onTap() {
    _timer?.cancel();
    if (_confirming) {
      setState(() => _confirming = false);
      widget.onConfirmed?.call();
      return;
    }
    setState(() => _confirming = true);
    _timer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _confirming = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onConfirmed != null;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(
        color: _confirming ? MyTvColors.red600 : MyTvColors.red200,
      ),
    );
    final foreground = _confirming ? Colors.white : MyTvColors.red600;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Material(
        color: _confirming ? MyTvColors.red600 : MyTvColors.red50,
        shape: shape,
        child: InkWell(
          onTap: enabled ? _onTap : null,
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 8,
              children: [
                if (widget.busy)
                  SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: foreground,
                    ),
                  )
                else
                  Icon(Icons.delete_outline, size: 18, color: foreground),
                Text(
                  _confirming ? 'Tap again to confirm' : 'Clear Device Data',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The web's Export Options dialog. Returns the choice, or null when
/// cancelled.
Future<ExportChoice?> showExportOptionsDialog({
  required BuildContext context,
  required bool serverConnected,
}) {
  return showDialog<ExportChoice>(
    context: context,
    barrierColor: Colors.black54,
    builder: (context) =>
        _ExportOptionsDialog(serverConnected: serverConnected),
  );
}

class _ExportOptionsDialog extends StatefulWidget {
  const _ExportOptionsDialog({required this.serverConnected});

  final bool serverConnected;

  @override
  State<_ExportOptionsDialog> createState() => _ExportOptionsDialogState();
}

class _ExportOptionsDialogState extends State<_ExportOptionsDialog> {
  ExportChoice _choice = ExportChoice.profile;

  @override
  Widget build(BuildContext context) {
    final options = [
      (
        ExportChoice.profile,
        'Profile Backup',
        "This profile's shows, sources, settings, and friends. Ideal for moving this profile to a new device or restoring after data loss.",
      ),
      (
        ExportChoice.showsOnly,
        'Shows-Only Backup',
        "This profile's show watch state only. Restoring leaves your sources, friends, and settings untouched.",
      ),
      (
        ExportChoice.full,
        'Full Server Backup',
        widget.serverConnected
            ? 'Every profile on your household server plus all account-scoped data. The in-app equivalent of copying the server database file.'
            : 'Every profile on your household server. Needs a connection to the server.',
      ),
      (
        ExportChoice.recommendations,
        'Export as Recommendations',
        'Export an encrypted bundle of your shows, which you can share directly with friends in your Friend Network!',
      ),
    ];

    return _OptionsDialog(
      title: 'Export Options',
      intro: const Text(
        "Choose what data you'd like to export.",
        style: _introStyle,
      ),
      options: [
        for (final (choice, title, description) in options)
          _OptionCard(
            title: title,
            description: description,
            selected: _choice == choice,
            enabled: choice != ExportChoice.full || widget.serverConnected,
            onTap: () => setState(() => _choice = choice),
          ),
      ],
      confirmLabel: 'Export Now',
      onConfirm: () => Navigator.of(context).pop(_choice),
    );
  }
}

/// The web's Import Strategy dialog for a profile backup. Only Merge &
/// Update restores on this device so far; the other two are shown, off, so
/// the choice looks as it does on the web. Returns true to import.
Future<bool> showImportStrategyDialog({
  required BuildContext context,
  required int showCount,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black54,
    builder: (context) => _OptionsDialog(
      title: 'Import Strategy',
      intro: Text.rich(
        TextSpan(
          children: [
            const TextSpan(text: 'You are about to import '),
            TextSpan(
              text: '$showCount',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: MyTvColors.indigo600,
              ),
            ),
            const TextSpan(
              text: ' shows. How would you like to handle this data?',
            ),
          ],
        ),
        style: _introStyle,
      ),
      options: [
        _OptionCard(
          title: 'Replace (Erase & Import)',
          description:
              "Erase this profile's existing data and use the backup as the source of truth. Not available on this device yet.",
          selected: false,
          enabled: false,
          onTap: () {},
        ),
        _OptionCard(
          title: 'Merge & Update',
          description:
              'Add shows missing from your library. Update existing shows if the backup has more recent watch progress.',
          selected: true,
          enabled: true,
          onTap: () {},
        ),
        _OptionCard(
          title: 'Import as Recommendations',
          description:
              "Import shows that don't match your library as recommendations. Not available on this device yet.",
          selected: false,
          enabled: false,
          onTap: () {},
        ),
      ],
      confirmLabel: 'Import Now',
      onConfirm: () => Navigator.of(context).pop(true),
    ),
  );
  return confirmed ?? false;
}

const _introStyle = TextStyle(fontSize: 14, color: MyTvColors.zinc500);

/// The web's choice dialog: a title, a line of explanation, radio cards,
/// and a grey footer with Cancel and the confirm button.
class _OptionsDialog extends StatelessWidget {
  const _OptionsDialog({
    required this.title,
    required this.intro,
    required this.options,
    required this.confirmLabel,
    required this.onConfirm,
  });

  final String title;
  final Widget intro;
  final List<Widget> options;
  final String confirmLabel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    // A button's textStyle replaces the theme's rather than merging, which
    // would drop the font.
    final buttonText = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w700);
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 448),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            boxShadow: myTvShadow2xl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: MyTvColors.zinc900,
                        ),
                      ),
                      const SizedBox(height: 8),
                      intro,
                      const SizedBox(height: 24),
                      for (final option in options) ...[
                        option,
                        if (option != options.last) const SizedBox(height: 12),
                      ],
                    ],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: const BoxDecoration(
                  color: MyTvColors.zinc50,
                  border: Border(top: BorderSide(color: MyTvColors.zinc100)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    spacing: 12,
                    children: [
                      Flexible(
                        child: TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          style: TextButton.styleFrom(
                            foregroundColor: MyTvColors.zinc600,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 10,
                            ),
                            textStyle: buttonText,
                          ),
                          child: const Text('Cancel'),
                        ),
                      ),
                      Flexible(
                        child: FilledButton(
                          onPressed: onConfirm,
                          style: FilledButton.styleFrom(
                            backgroundColor: MyTvColors.indigo600,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 10,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            textStyle: buttonText,
                          ),
                          child: Text(confirmLabel),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One of the dialog's choices, with the web's radio-card look.
class _OptionCard extends StatelessWidget {
  const _OptionCard({
    required this.title,
    required this.description,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String title;
  final String description;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(
        color: selected ? MyTvColors.indigo500 : MyTvColors.zinc200,
      ),
    );
    return Semantics(
      selected: selected,
      enabled: enabled,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Material(
          color: selected ? MyTvColors.indigo50 : Colors.white,
          shape: shape,
          child: InkWell(
            onTap: enabled ? onTap : null,
            customBorder: shape,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 18,
                      color: selected
                          ? MyTvColors.indigo600
                          : MyTvColors.zinc400,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: MyTvColors.zinc900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          description,
                          style: const TextStyle(
                            fontSize: 12,
                            color: MyTvColors.zinc500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
