// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../device/browser.dart';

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

  /// A share code of every show, for friends.
  recommendations,
}

/// The web's Manage Data page. Its Danger Zone adds Clear Device Data
/// after the web's Delete All My Data, because a device can hold profiles
/// that are on no server, and nothing else removes them.
class ManageDataPage extends StatelessWidget {
  const ManageDataPage({
    super.key,
    required this.exporting,
    required this.importing,
    required this.serverConnected,
    required this.deleteAvailability,
    required this.isDeletingData,
    required this.isResettingDevice,
    required this.savingConfig,
    required this.onExport,
    required this.onImport,
    required this.onDeleteProfileData,
    required this.onResetDeviceData,
  });

  final bool exporting;
  final bool importing;

  /// Full Server Backup needs the server.
  final bool serverConnected;

  /// Where Delete All My Data can run, by the same rules as Replace.
  final ProfileResetAvailability deleteAvailability;
  final bool isDeletingData;
  final bool isResettingDevice;
  final bool savingConfig;

  /// [anchor] is where an iPad or Mac points the share sheet.
  final void Function(ExportChoice choice, BuildContext anchor) onExport;

  /// Picks a file and restores it; [anchor] is where its dialogs open.
  final void Function(BuildContext anchor) onImport;
  final VoidCallback onDeleteProfileData;
  final VoidCallback onResetDeviceData;

  /// One wipe at a time, and none while settings are being saved.
  bool get busy => isDeletingData || isResettingDevice || savingConfig;

  @override
  Widget build(BuildContext context) {
    final deleteNote = switch (deleteAvailability) {
      ProfileResetAvailability.onServer ||
      ProfileResetAvailability.onDevice => null,
      ProfileResetAvailability.needsConnection =>
        'Needs a connection to the server.',
      ProfileResetAvailability.notSyncing =>
        "This profile isn't syncing here; reload it from the server first.",
    };
    return UtilityPage(
      title: 'Manage Data',
      subtitle: 'Import, export, or delete your data',
      children: [
        UtilitySection(
          icon: Icons.storage_outlined,
          title: 'Import & Export',
          description:
              "Save this profile to a file, or merge a backup into it. A Full Server Backup of every profile is available while connected to the household server.",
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
          titleColor: MyTvPalette.of(context).danger,
          iconBackground: MyTvPalette.of(context).dangerTint,
          iconColor: MyTvPalette.of(context).danger,
          description:
              "Permanently delete this profile's data (shows, sources, recommendations, friends). Other profiles are unaffected. This cannot be undone unless you have an exported backup.",
          children: [
            _TapTwiceButton(
              label: 'Delete All My Data',
              busy: isDeletingData,
              onConfirmed: busy || deleteNote != null
                  ? null
                  : onDeleteProfileData,
            ),
            if (deleteNote != null) ...[
              const SizedBox(height: 8),
              Text(deleteNote, style: _noteStyle(context)),
            ],
            const SizedBox(height: 24),
            Text(
              'Clear everything MyTV keeps on this device, including changes not yet synced. The household server is not affected.',
              style: _descriptionStyle(context),
            ),
            // The installed web app cannot remove itself; the device does.
            if (kIsWeb && runningAsInstalledApp) ...[
              const SizedBox(height: 8),
              Text(
                'To remove the app as well, press and hold its icon and remove it, or on a computer choose Uninstall in its menu.',
                style: _descriptionStyle(context),
              ),
            ],
            const SizedBox(height: 16),
            _TapTwiceButton(
              label: 'Clear Device Data',
              busy: isResettingDevice,
              onConfirmed: busy ? null : onResetDeviceData,
            ),
          ],
        ),
      ],
    );
  }
}

/// The web's red Delete All My Data button: the first tap asks, a second
/// within 3 s confirms.
class _TapTwiceButton extends StatefulWidget {
  const _TapTwiceButton({
    required this.label,
    required this.busy,
    required this.onConfirmed,
  });

  final String label;
  final bool busy;
  final VoidCallback? onConfirmed;

  @override
  State<_TapTwiceButton> createState() => _TapTwiceButtonState();
}

class _TapTwiceButtonState extends State<_TapTwiceButton> {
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
    final palette = MyTvPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(
        color: _confirming ? palette.danger : palette.dangerBorder,
      ),
    );
    final foreground = _confirming ? palette.onDanger : palette.danger;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Material(
        color: _confirming ? palette.danger : palette.dangerTint,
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
                  _confirming ? 'Tap again to confirm' : widget.label,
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
        'This profile, for moving it to a new device or restoring it after data loss.',
      ),
      (
        ExportChoice.showsOnly,
        'Shows-Only Backup',
        "This profile's shows and watch progress. Restoring it leaves everything else as it is.",
      ),
      (
        ExportChoice.full,
        'Full Server Backup',
        widget.serverConnected
            ? 'Every profile on the household server.'
            : 'Every profile on the household server. Needs a connection to the server.',
      ),
      (
        ExportChoice.recommendations,
        'Export as Recommendations',
        'Export a bundle of your shows, which you can share directly with friends in your Friend Network!',
      ),
    ];

    return _OptionsDialog(
      title: 'Export Options',
      intro: Text(
        "Choose what data you'd like to export.",
        style: _introStyle(context),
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

/// How Import Data should apply a profile backup.
sealed class ImportStrategy {
  const ImportStrategy();
}

/// Replace (Erase & Import): the backup becomes the profile's data.
class ReplaceImportStrategy extends ImportStrategy {
  const ReplaceImportStrategy();
}

/// Merge & Update: restore into the active profile.
class MergeImportStrategy extends ImportStrategy {
  const MergeImportStrategy();
}

/// Import as Recommendations, from [recommenderName] as typed (blank when
/// left empty).
class RecommendationsImportStrategy extends ImportStrategy {
  const RecommendationsImportStrategy(this.recommenderName);

  final String recommenderName;
}

/// Where Replace or Delete All My Data can run for the active profile.
enum ProfileResetAvailability {
  /// Through the server, which tells the profile's other devices.
  onServer,

  /// On this device, for a profile only on it.
  onDevice,

  /// The profile is on a server that cannot be reached now.
  needsConnection,

  /// The user kept this device's copy apart after a reset; it has to be
  /// reloaded from the server before the server's copy can be replaced.
  notSyncing,
}

/// The web's Import Strategy dialog for a profile backup. Returns null when
/// cancelled.
Future<ImportStrategy?> showImportStrategyDialog({
  required BuildContext context,
  required int showCount,
  required ProfileResetAvailability replace,
}) {
  return showDialog<ImportStrategy>(
    context: context,
    barrierColor: Colors.black54,
    builder: (context) =>
        _ImportStrategyDialog(showCount: showCount, replace: replace),
  );
}

class _ImportStrategyDialog extends StatefulWidget {
  const _ImportStrategyDialog({required this.showCount, required this.replace});

  final int showCount;
  final ProfileResetAvailability replace;

  @override
  State<_ImportStrategyDialog> createState() => _ImportStrategyDialogState();
}

class _ImportStrategyDialogState extends State<_ImportStrategyDialog> {
  final _recommenderName = TextEditingController();
  _Choice _choice = _Choice.merge;

  @override
  void dispose() {
    _recommenderName.dispose();
    super.dispose();
  }

  void _confirm() {
    Navigator.of(context).pop(switch (_choice) {
      _Choice.replace => const ReplaceImportStrategy(),
      _Choice.merge => const MergeImportStrategy(),
      _Choice.recommendations => RecommendationsImportStrategy(
        _recommenderName.text,
      ),
    });
  }

  @override
  Widget build(BuildContext context) {
    return _OptionsDialog(
      title: 'Import Strategy',
      intro: Text.rich(
        TextSpan(
          children: [
            const TextSpan(text: 'Importing '),
            TextSpan(
              text: '${widget.showCount}',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: MyTvPalette.of(context).accent,
              ),
            ),
            const TextSpan(
              text: ' shows. How would you like to handle this data?',
            ),
          ],
        ),
        style: _introStyle(context),
      ),
      options: [
        _OptionCard(
          title: 'Replace (Erase & Import)',
          description: switch (widget.replace) {
            ProfileResetAvailability.onServer ||
            ProfileResetAvailability.onDevice => _replaceDescription,
            ProfileResetAvailability.needsConnection =>
              '$_replaceDescription Needs a connection to the server.',
            ProfileResetAvailability.notSyncing =>
              "$_replaceDescription This profile isn't syncing here; reload "
                  'it from the server first.',
          },
          selected: _choice == _Choice.replace,
          enabled:
              widget.replace == ProfileResetAvailability.onServer ||
              widget.replace == ProfileResetAvailability.onDevice,
          onTap: () => setState(() => _choice = _Choice.replace),
        ),
        _OptionCard(
          title: 'Merge & Update',
          description:
              'Add missing shows and update existing when the backup has more recent watch progress.',
          selected: _choice == _Choice.merge,
          enabled: true,
          onTap: () => setState(() => _choice = _Choice.merge),
        ),
        _OptionCard(
          title: 'Import as Recommendations',
          description:
              "Import shows that don't match your library as recommendations.",
          selected: _choice == _Choice.recommendations,
          enabled: true,
          onTap: () => setState(() => _choice = _Choice.recommendations),
        ),
      ],
      footer: _choice == _Choice.recommendations
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const FieldLabel('Recommender Name (Optional)'),
                TextField(
                  controller: _recommenderName,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _confirm(),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: MyTvPalette.of(context).text,
                  ),
                  decoration: myTvInputDecoration(
                    context,
                    hint: 'e.g. Backup, John Doe',
                    fillColor: MyTvPalette.of(context).surfaceMuted,
                    borderColor: Colors.transparent,
                  ),
                ),
              ],
            )
          : null,
      confirmLabel: 'Import Now',
      onConfirm: _confirm,
    );
  }
}

enum _Choice { replace, merge, recommendations }

const _replaceDescription =
    "Erase this profile's existing data and use the backup as the source of truth.";

TextStyle _introStyle(BuildContext context) =>
    TextStyle(fontSize: 14, color: MyTvPalette.of(context).textSecondary);

// UtilitySection's description, for the Danger Zone's second action.
TextStyle _descriptionStyle(BuildContext context) => TextStyle(
  fontSize: 14,
  height: 1.625,
  color: MyTvPalette.of(context).textSecondary,
);

TextStyle _noteStyle(BuildContext context) =>
    TextStyle(fontSize: 13, color: MyTvPalette.of(context).textSecondary);

/// The web's choice dialog: a title, a line of explanation, radio cards,
/// and a grey footer with Cancel and the confirm button.
class _OptionsDialog extends StatelessWidget {
  const _OptionsDialog({
    required this.title,
    required this.intro,
    required this.options,
    required this.confirmLabel,
    required this.onConfirm,
    this.footer,
  });

  final String title;
  final Widget intro;
  final List<Widget> options;

  /// Shown under the options, such as a field the picked option needs.
  final Widget? footer;
  final String confirmLabel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    // A button's textStyle replaces the theme's rather than merging, which
    // would drop the font.
    final buttonText = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w700);
    final palette = MyTvPalette.of(context);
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
            color: palette.surface,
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
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: palette.text,
                        ),
                      ),
                      const SizedBox(height: 8),
                      intro,
                      const SizedBox(height: 24),
                      for (final option in options) ...[
                        option,
                        if (option != options.last) const SizedBox(height: 12),
                      ],
                      if (footer case final footer?) ...[
                        const SizedBox(height: 16),
                        footer,
                      ],
                    ],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.surfaceInset,
                  border: Border(top: BorderSide(color: palette.border)),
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
                            foregroundColor: palette.textMedium,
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
                            backgroundColor: palette.accent,
                            foregroundColor: palette.onAccent,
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
    final palette = MyTvPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: selected ? palette.focus : palette.borderStrong),
    );
    return Semantics(
      selected: selected,
      enabled: enabled,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Material(
          color: selected ? palette.accentTint : palette.surface,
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
                      color: selected ? palette.accent : palette.textTertiary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: palette.text,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          description,
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textSecondary,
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
