// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../generated/app_metadata.dart';
import '../generated/shared_messages.dart';
import '../home/home_snapshot.dart';
import '../home/page_header.dart';
import '../legal/mytv_legal.dart';
import '../shows/just_watch_credit.dart';
import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';
import '../update/web_build_update.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    required this.data,
    required this.useHouseholdSources,
    required this.searchForMatchesWhenAddingShows,
    required this.onUseHouseholdSourcesChanged,
    required this.onSearchForMatchesWhenAddingShowsChanged,
    required this.onOpenLocalConfiguration,
    required this.onOpenManageData,
    required this.profileName,
    required this.refreshingShowData,
    required this.showRefreshSpinner,
    required this.onRefreshShowData,
    required this.onManageSources,
    required this.onOpenLink,
    required this.webBuildUpdate,
    this.onOpenStorageRisk,
    this.onOpenCertificatePanel,
    this.onOpenDeviceSetup,
    this.profileButton,
  });

  final HomeSnapshot data;
  final bool useHouseholdSources;
  final bool searchForMatchesWhenAddingShows;

  /// Called after the user confirms; resolves to whether the change was
  /// saved, and reports any failure itself.
  final Future<bool> Function(bool value) onUseHouseholdSourcesChanged;
  final ValueChanged<bool> onSearchForMatchesWhenAddingShowsChanged;

  /// The utility pages are opened by the home screen, which rebuilds them
  /// as its state changes; a page built here would keep the values it was
  /// opened with.
  final VoidCallback onOpenLocalConfiguration;
  final VoidCallback onOpenManageData;

  /// The header subtitle, as on the web.
  final String profileName;

  /// While true the Refresh button is disabled; [showRefreshSpinner] turns
  /// its icon into a spinner once the refresh has run long enough to need
  /// one (see `ReloadSpinnerTiming`).
  final bool refreshingShowData;
  final bool showRefreshSpinner;
  final VoidCallback onRefreshShowData;
  final VoidCallback onManageSources;

  /// Opens a web link in the browser, reporting a failure itself.
  final Future<void> Function(Uri url) onOpenLink;

  /// About shows a newer build on the server and offers to reload into it.
  /// The dialog listens to it directly, since a dialog does not rebuild
  /// with the home screen.
  final WebBuildUpdate webBuildUpdate;

  /// Opens the page explaining that this device's data could be lost (see
  /// `StorageRiskPage`). Null when it is safe, which hides the note.
  final VoidCallback? onOpenStorageRisk;

  /// Opens the panel for installing the server's certificate. Null when the
  /// server's Caddy has none, which hides the button.
  final VoidCallback? onOpenCertificatePanel;

  /// Opens the QR code another device scans to open MyTV; null hides it, when
  /// the server gives no HTTPS address for the web build.
  final VoidCallback? onOpenDeviceSetup;
  final Widget? profileButton;

  @override
  Widget build(BuildContext context) {
    final session = data.session;
    final usingLocalProfiles = session.instanceId.isEmpty;
    final householdSourcesAvailable =
        !usingLocalProfiles && session.accountSettings.householdSources;
    final palette = MyTvPalette.of(context);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        PageHeader(
          title: 'Settings',
          subtitle: profileName,
          leading: profileButton,
          trailing: PageIconButton.outlined(
            icon: Icons.refresh,
            tooltip: 'Refresh Watchlist data',
            onPressed: refreshingShowData ? null : onRefreshShowData,
            busy: showRefreshSpinner,
          ),
        ),
        if (onOpenStorageRisk case final onOpenStorageRisk?) ...[
          _StorageRiskNote(onTap: onOpenStorageRisk),
          const SizedBox(height: 32),
        ],
        const _SectionTitle('App Settings'),
        _SettingsGroup(
          children: [
            _ToggleRow(
              icon: Icons.auto_awesome,
              iconBackground: palette.accentTint,
              iconColor: palette.onAccentTint,
              label: 'Search for Matches When Adding Shows',
              value: searchForMatchesWhenAddingShows,
              onChanged: onSearchForMatchesWhenAddingShowsChanged,
            ),
            _ToggleRow(
              icon: Icons.home_outlined,
              iconBackground: palette.surfaceMuted,
              iconColor: palette.textMedium,
              label: 'Household Sources',
              // The web always has a server; Flutter offers the switch only
              // while connected to one with household sources turned on.
              note: householdSourcesAvailable
                  ? null
                  : 'Available when connected to a household server.',
              value: householdSourcesAvailable && useHouseholdSources,
              onChanged: householdSourcesAvailable
                  ? (value) => _confirmHouseholdSources(context, value)
                  : null,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
          child: Text(
            'Disabling show search will use manual entry by default. Household Sources shares one source list across the household when both the server and this device opt in.',
            style: TextStyle(
              fontSize: 10,
              height: 1.625,
              color: palette.textTertiary,
            ),
          ),
        ),
        const SizedBox(height: 32),
        const _SectionTitle('Utilities'),
        WideButton(
          icon: Icons.wifi_tethering,
          label: 'Local Configuration',
          onPressed: onOpenLocalConfiguration,
        ),
        const SizedBox(height: 12),
        WideButton(
          icon: Icons.sensors,
          label: 'Manage Sources',
          onPressed: onManageSources,
        ),
        const SizedBox(height: 12),
        WideButton(
          icon: Icons.storage_outlined,
          label: 'Manage Data',
          onPressed: onOpenManageData,
        ),
        if (onOpenCertificatePanel case final onOpenCertificatePanel?) ...[
          const SizedBox(height: 12),
          WideButton(
            icon: Icons.verified_user_outlined,
            label: 'Server Certificate',
            onPressed: onOpenCertificatePanel,
          ),
        ],
        if (onOpenDeviceSetup case final onOpenDeviceSetup?) ...[
          const SizedBox(height: 12),
          WideButton(
            icon: Icons.qr_code_2,
            label: SharedMessages.deviceSetupTitle,
            onPressed: onOpenDeviceSetup,
          ),
        ],
        const SizedBox(height: 48),
        Center(child: _AboutPill(onTap: () => _showMyTvAboutDialog(context))),
      ],
    );
  }

  /// Asks before switching, as the web does, because turning household
  /// sources on merges this device's sources into the shared list.
  Future<void> _confirmHouseholdSources(BuildContext context, bool enable) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black54,
      builder: (context) => _HouseholdSourcesConfirmDialog(
        enable: enable,
        profileName: profileName,
        onConfirm: () => onUseHouseholdSourcesChanged(enable),
      ),
    );
  }

  Future<void> _showMyTvAboutDialog(BuildContext context) {
    final session = data.session;
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black38,
      builder: (context) => _MyTvAboutDialog(
        serverName: session.instanceId.isNotEmpty ? session.serverName : null,
        serverHost: Uri.tryParse(data.config.serverBaseUrl.trim())?.authority,
        onOpenLink: onOpenLink,
        webBuildUpdate: webBuildUpdate,
      ),
    );
  }
}

class _HouseholdSourcesConfirmDialog extends StatefulWidget {
  const _HouseholdSourcesConfirmDialog({
    required this.enable,
    required this.profileName,
    required this.onConfirm,
  });

  final bool enable;
  final String profileName;
  final Future<bool> Function() onConfirm;

  @override
  State<_HouseholdSourcesConfirmDialog> createState() =>
      _HouseholdSourcesConfirmDialogState();
}

class _HouseholdSourcesConfirmDialogState
    extends State<_HouseholdSourcesConfirmDialog> {
  bool _saving = false;

  Future<void> _confirm() async {
    setState(() => _saving = true);
    final saved = await widget.onConfirm();
    if (!mounted) return;
    // On failure the dialog stays open to try again, as on the web.
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enable = widget.enable;
    // Flutter's switch is per device (see docs/architecture.md), so the
    // copy describes what happens to this device's sources rather than the
    // web's account-wide switch.
    final title = enable
        ? 'Switch to Household Sources?'
        : 'Switch back to device sources?';
    final body = enable
        ? '${widget.profileName}\'s sources on this device will be merged '
              'with the list shared by every profile on this server. A source '
              'with the same name takes the household version, household '
              'sources missing here are added, and sources only on this '
              'device are added to the shared list for everyone.'
        : 'This device keeps the sources it has now, but changes to them '
              'stay on this device and are no longer shared with the '
              'household. Sources already added to the shared list stay '
              'there.';

    final palette = MyTvPalette.of(context);
    return PopScope(
      canPop: !_saving,
      child: WebDialogCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: palette.accentTint,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                Icons.home_outlined,
                size: 22,
                color: palette.onAccentTint,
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
            Text(
              body,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                height: 1.625,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 24),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: DialogButton(
                    label: 'Cancel',
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                ),
                Expanded(
                  child: DialogButton(
                    label: enable ? 'Enable' : 'Disable',
                    primary: true,
                    busy: _saving,
                    onPressed: _saving ? null : _confirm,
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

/// Ported from the web's About dialog, plus View licenses, because Flutter
/// must show its bundled packages' licenses.
class _MyTvAboutDialog extends StatefulWidget {
  const _MyTvAboutDialog({
    required this.onOpenLink,
    required this.webBuildUpdate,
    this.serverName,
    this.serverHost,
  });

  final Future<void> Function(Uri url) onOpenLink;
  final WebBuildUpdate webBuildUpdate;

  /// Shown only while connected, as the web always is.
  final String? serverName;

  /// The configured server's host and port, where the web shows its own.
  final String? serverHost;

  @override
  State<_MyTvAboutDialog> createState() => _MyTvAboutDialogState();
}

class _MyTvAboutDialogState extends State<_MyTvAboutDialog> {
  static final _tmdbUrl = Uri.parse('https://www.themoviedb.org/');

  /// Why the last reload failed, shown under its button until the next try.
  String? _reloadError;

  // The app looks for a new build when it starts and when it comes back to
  // the foreground; looking again here means About offers Reload to update
  // whenever there is one, and Reload app only when this is the server's
  // build. The open dialog follows the answer (it listens to the update).
  @override
  void initState() {
    super.initState();
    unawaited(widget.webBuildUpdate.check());
  }

  /// Downloads the server's build and restarts the app with it, whether or
  /// not a newer one was found: Reload to update and Reload app are the same
  /// download. A failure says why here, since a toast behind the dialog
  /// would go unseen.
  Future<void> _reload() async {
    setState(() => _reloadError = null);
    try {
      await widget.webBuildUpdate.reload(evenIfCurrent: true);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _reloadError = describeReloadFailure(
          error,
          widget.serverHost ?? 'this address',
        ),
      );
    }
  }

  late final TapGestureRecognizer _tmdbLink = TapGestureRecognizer()
    ..onTap = () => widget.onOpenLink(_tmdbUrl);
  late final TapGestureRecognizer _justWatchLink = TapGestureRecognizer()
    ..onTap = () => widget.onOpenLink(justWatchUrl);

  @override
  void dispose() {
    _tmdbLink.dispose();
    _justWatchLink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final serverName = widget.serverName;
    final serverHost = widget.serverHost;
    final repoUrl = Uri.tryParse(myTvRepoUrl);
    final palette = MyTvPalette.of(context);
    final smallGrey = TextStyle(fontSize: 12, color: palette.textSecondary);

    return WebDialogCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: palette.accent,
              borderRadius: BorderRadius.circular(16),
              // Tailwind `shadow-lg shadow-indigo-200`.
              boxShadow: [
                BoxShadow(
                  color: palette.accentFaint,
                  offset: const Offset(0, 10),
                  blurRadius: 15,
                  spreadRadius: -3,
                ),
                BoxShadow(
                  color: palette.accentFaint,
                  offset: const Offset(0, 4),
                  blurRadius: 6,
                  spreadRadius: -4,
                ),
              ],
            ),
            child: Icon(Icons.tv, size: 28, color: palette.onAccent),
          ),
          if (serverName != null && serverName.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
              child: Text(
                serverName,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.textStrong,
                ),
              ),
            ),
          if (serverHost != null && serverHost.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: SelectableText(
                serverHost,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: palette.textSecondary,
                ),
              ),
            ),
          const SizedBox(height: 12),
          Text(
            'MyTV Tracker',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.45,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            myTvDisplayVersion.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(height: 4),
          // Shown even without a stamp, so a launch that skipped the npm
          // wrapper reads as unstamped rather than as a missing line.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: SelectableText(
              myTvBuildStamp.isNotEmpty
                  ? 'Build $myTvBuildStamp'
                  : 'Build: unstamped (dev)',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                color: palette.textTertiary,
              ),
            ),
          ),
          ListenableBuilder(
            listenable: widget.webBuildUpdate,
            builder: (context, _) {
              final update = widget.webBuildUpdate;
              if (!update.canReload) return const SizedBox.shrink();
              final available = update.available;
              final error = _reloadError;
              return Padding(
                padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
                child: Column(
                  children: [
                    if (available == null)
                      DialogButton(
                        label: 'Reload app',
                        busy: update.reloading,
                        onPressed: update.reloading ? null : _reload,
                      )
                    else ...[
                      Text(
                        'A new version is on the server',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: palette.textStrong,
                        ),
                      ),
                      if (available.stamp.isNotEmpty &&
                          available.stamp != myTvBuildStamp)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: SelectableText(
                            'Build ${available.stamp}',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              color: palette.textTertiary,
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      DialogButton(
                        label: 'Reload to update',
                        primary: true,
                        busy: update.reloading,
                        onPressed: update.reloading ? null : _reload,
                      ),
                    ],
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          error,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: palette.danger),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 20),
          Text('© 2026 Jeffrey Orlin', style: smallGrey),
          const SizedBox(height: 4),
          Text(
            'Licensed under $myTvLicenseName',
            textAlign: TextAlign.center,
            style: smallGrey,
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text.rich(
              TextSpan(
                text: 'This product uses the ',
                children: [
                  TextSpan(
                    text: 'TMDB',
                    style: const TextStyle(
                      decoration: TextDecoration.underline,
                    ),
                    recognizer: _tmdbLink,
                    mouseCursor: SystemMouseCursors.click,
                  ),
                  const TextSpan(
                    text:
                        ' API but is not endorsed or certified by TMDB. '
                        'Where-to-watch data is from ',
                  ),
                  TextSpan(
                    text: 'JustWatch',
                    style: const TextStyle(
                      decoration: TextDecoration.underline,
                    ),
                    recognizer: _justWatchLink,
                    mouseCursor: SystemMouseCursors.click,
                  ),
                  const TextSpan(text: '.'),
                ],
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10,
                height: 1.625,
                color: palette.textTertiary,
              ),
            ),
          ),
          const SizedBox(height: 24),
          if (repoUrl != null && myTvRepoUrl.isNotEmpty) ...[
            _AboutLinkButton(
              icon: Icons.open_in_new,
              label: 'View on GitHub',
              onTap: () => widget.onOpenLink(repoUrl),
            ),
            const SizedBox(height: 8),
          ],
          _AboutLinkButton(
            icon: Icons.article_outlined,
            label: 'View licenses',
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'MyTV Tracker',
              applicationVersion: myTvDisplayVersion,
              applicationLegalese: myTvApplicationLegalese,
            ),
          ),
          const SizedBox(height: 20),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              foregroundColor: palette.textTertiary,
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            ),
            child: const Text(
              'CLOSE',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The web's settings card: white, `rounded-2xl`, a zinc-200 border and
/// zinc-100 lines between rows.
class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.borderStrong),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) Divider(height: 1, color: palette.border),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// A settings row with an icon tile, a label and the web's toggle. The
/// whole row toggles, which is easier to hit on a phone than the web's
/// switch alone.
class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.icon,
    required this.iconBackground,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.onChanged,
    this.note,
  });

  final IconData icon;
  final Color iconBackground;
  final Color iconColor;
  final String label;

  /// A short line under the label, for why the toggle is unavailable.
  final String? note;
  final bool value;

  /// Null disables the row.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    final note = this.note;
    final palette = MyTvPalette.of(context);
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        enabled: onChanged != null,
        child: InkWell(
          onTap: onChanged == null ? null : () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: iconBackground,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, size: 18, color: iconColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: palette.textStrong,
                        ),
                      ),
                      if (note != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          note,
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textTertiary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _Toggle(value: value, enabled: onChanged != null),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The web's switch (`w-12 h-6`): indigo when on, zinc when off, with a
/// small white knob. Taps go to the row around it.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.value, required this.enabled});

  final bool value;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 48,
        height: 24,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: value
              ? MyTvPalette.of(context).accent
              : MyTvPalette.of(context).surfaceStrong,
          borderRadius: BorderRadius.circular(12),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 150),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 16,
            height: 16,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
          color: MyTvPalette.of(context).textTertiary,
        ),
      ),
    );
  }
}

/// The amber note at the top of Settings when this device's data has no
/// copy anywhere else. It only links to the explanation, because what can
/// be done about it takes more than a line to say.
class _StorageRiskNote extends StatelessWidget {
  const _StorageRiskNote({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final tint = palette.warning;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: tint.border ?? palette.borderStrong),
    );
    return Material(
      color: tint.background,
      shape: shape,
      child: InkWell(
        onTap: onTap,
        customBorder: shape,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 20,
                color: tint.foreground,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Your data is local to this device',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: palette.textStrong,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'It can be cleared by the browser. Learn more',
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, size: 20, color: palette.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// The web's small grey About pill at the foot of the page.
class _AboutPill extends StatelessWidget {
  const _AboutPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Material(
      color: palette.surfaceMuted,
      shape: const StadiumBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.info_outline, size: 12, color: palette.textSecondary),
              const SizedBox(width: 8),
              Text(
                'About',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The web About dialog's grey View on GitHub button.
class _AboutLinkButton extends StatelessWidget {
  const _AboutLinkButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Material(
      color: palette.surfaceMuted,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Icon(icon, size: 14, color: palette.textStrong),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.textStrong,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
