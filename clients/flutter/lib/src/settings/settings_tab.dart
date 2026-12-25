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
import '../shows/show_payload_helper.dart';
import '../sources/household_sources_service.dart';
import '../shows/just_watch_credit.dart';
import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';
import '../update/release_check.dart';
import '../update/web_build_update.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    required this.data,
    required this.useHouseholdSources,
    required this.searchForMatchesWhenAddingShows,
    required this.loadHouseholdSourcesStatus,
    required this.onHouseholdSourcesChanged,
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
    required this.releaseCheck,
    this.onOpenStorageRisk,
    this.onOpenCertificatePanel,
    this.onOpenDeviceSetup,
    this.profileButton,
  });

  final HomeSnapshot data;
  final bool useHouseholdSources;
  final bool searchForMatchesWhenAddingShows;

  /// What the join and leave confirmations show.
  final Future<HouseholdSourcesStatus> Function() loadHouseholdSourcesStatus;

  /// Called after the user confirms joining ([use] true) or leaving, with
  /// what leaving does with the profile's own list (`restore` or `copy`);
  /// resolves to whether the change was saved, and reports any failure
  /// itself.
  final Future<bool> Function(bool use, String? leave)
  onHouseholdSourcesChanged;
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

  /// The check for new releases, which About turns on and off. Listened to
  /// by the dialog for the same reason.
  final ReleaseCheck releaseCheck;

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
    final palette = MyTvPalette.of(context);
    // Offline a profile can switch only while this device holds the
    // household list. One only on this device can't start the list, since
    // that takes a copy of its own list on the server, so it can only join
    // one in use; one about to join the server chooses once it has.
    final deviceOnly = session.deviceOnlyProfileIds.contains(
      session.activeProfileId,
    );
    final offline = session.instanceId.isEmpty;
    final householdSourcesNote = data.householdSourcesAside
        ? null
        : session.waitingToJoinProfileIds.contains(session.activeProfileId)
        ? 'Available once this profile has joined the server.'
        : deviceOnly && !useHouseholdSources && !data.householdSourcesInUse
        ? 'Needs a profile on the server to turn it on first.'
        : offline && !data.holdsHouseholdList
        ? 'Needs a connection to the server.'
        : null;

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
        const _SectionTitle('Options'),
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
              note: householdSourcesNote,
              value: useHouseholdSources,
              onChanged: householdSourcesNote == null
                  ? (value) => _confirmHouseholdSources(context, value)
                  : null,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
          child: Text(
            'Turning off show search adds shows by manual entry. Household Sources shares one source list among the profiles that turn it on; your own list is kept and can be restored when you turn it off.',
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

  /// Asks before switching, as the web does: leaving chooses which list to
  /// keep. For a list that is gone, turning it off is the answer to what
  /// becomes of its sources.
  Future<void> _confirmHouseholdSources(BuildContext context, bool join) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black54,
      builder: (context) => HouseholdSourcesDialog(
        prompt: join
            ? HouseholdSourcesPrompt.join
            : data.householdSourcesAside
            ? HouseholdSourcesPrompt.gone
            : HouseholdSourcesPrompt.leave,
        loadStatus: loadHouseholdSourcesStatus,
        onConfirm: (leave) => onHouseholdSourcesChanged(join, leave),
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
        releaseCheck: releaseCheck,
      ),
    );
  }
}

/// What [HouseholdSourcesDialog] asks.
enum HouseholdSourcesPrompt {
  join,
  leave,

  /// The household list a profile on this device alone was using is gone, so
  /// its user says what to do with the copy here
  /// (`SessionBootstrapService.setHouseholdSourcesAside`). The answers are
  /// those of leaving, since the profile stops using the list either way.
  gone,
}

/// The confirmation for joining or leaving the household source list, as
/// the web's (`src/components/HouseholdSourcesDialog.tsx`).
@visibleForTesting
class HouseholdSourcesDialog extends StatefulWidget {
  const HouseholdSourcesDialog({
    super.key,
    required this.prompt,
    required this.loadStatus,
    required this.onConfirm,
  });

  final HouseholdSourcesPrompt prompt;
  final Future<HouseholdSourcesStatus> Function() loadStatus;

  /// Called with null to join, or `restore` or `copy` to leave; resolves to
  /// whether it was saved.
  final Future<bool> Function(String? leave) onConfirm;

  @override
  State<HouseholdSourcesDialog> createState() => _HouseholdSourcesDialogState();
}

class _HouseholdSourcesDialogState extends State<HouseholdSourcesDialog> {
  late final Future<HouseholdSourcesStatus> _status = widget.loadStatus();

  /// The button saving: `join`, `restore` or `copy`.
  String? _saving;

  Future<void> _confirm(String? leave) async {
    setState(() => _saving = leave ?? 'join');
    final saved = await widget.onConfirm(leave);
    if (!mounted) return;
    // On failure the dialog stays open to try again, as on the web.
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() => _saving = null);
    }
  }

  static String _sources(int count) =>
      count == 1 ? '1 source' : '$count sources';

  // How the profile's list from before it joined compares with the
  // household's.
  static String _comparison(HouseholdSourcesStatus status) {
    if (status.ownSourceCount == 0) {
      return 'Your prior list of sources was empty.';
    }
    final extra =
        'has ${_sources(status.ownOnlyCount)} missing from the household list';
    if (status.ownOnlyCount > 0 && status.householdOnlyCount > 0) {
      return 'Your old list $extra, and lacks ${status.householdOnlyCount} '
          'that it has.';
    }
    if (status.ownOnlyCount > 0) return 'Your old list $extra.';
    if (status.householdOnlyCount > 0) {
      return 'Your old list is missing ${_sources(status.householdOnlyCount)} '
          'compared to the household list.';
    }
    return 'Your old list has the same sources as the household list.';
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final busy = _saving != null;
    final gone = widget.prompt == HouseholdSourcesPrompt.gone;
    final cancel = DialogButton(
      label: gone ? 'Not now' : 'Cancel',
      onPressed: busy ? null : () => Navigator.of(context).pop(),
    );
    return PopScope(
      canPop: !busy,
      child: WebDialogCard(
        child: FutureBuilder<HouseholdSourcesStatus>(
          future: _status,
          builder: (context, snapshot) {
            final status = snapshot.data;
            final String title;
            String? body;
            Widget? buttons;
            if (widget.prompt == HouseholdSourcesPrompt.join) {
              title = status == null
                  ? 'Turn On Household Sources?'
                  : status.householdInUse
                  ? 'Join Household Sources?'
                  : 'Start Household Sources?';
              if (status != null) {
                body = status.householdInUse
                    ? "You'll use the household list of sources. Your own list is kept in case you turn this off."
                    : 'Your ${_sources(status.ownSourceCount)} become the household list. Other profiles can turn on Household Sources to share it. Your own list is kept in case you turn this off.';
                buttons = Row(
                  spacing: 8,
                  children: [
                    Expanded(child: cancel),
                    Expanded(
                      child: DialogButton(
                        label: status.householdInUse ? 'Join' : 'Turn On',
                        primary: true,
                        busy: _saving == 'join',
                        onPressed: busy ? null : () => _confirm(null),
                      ),
                    ),
                  ],
                );
              }
            } else {
              title = gone
                  ? 'Household Sources is no longer available'
                  : 'Stop using Household Sources?';
              if (status != null) {
                final joined = ShowPayloadHelper.formatDate(
                  status.householdJoinedAt,
                );
                body = [
                  if (gone)
                    'The household list this profile used is gone from the server, or this device now uses a different server. You can keep its sources or go back to your own list.'
                  else if (joined != null)
                    'You joined Household Sources on $joined.',
                  _comparison(status),
                  if (!gone && !status.householdInUse)
                    'No other profile uses the household list, so it will be deleted.',
                ].join(' ');
                buttons = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    DialogButton(
                      label: status.ownSourceCount > 0
                          ? 'Restore my old sources'
                          : 'Start with no sources',
                      primary: true,
                      busy: _saving == 'restore',
                      onPressed: busy ? null : () => _confirm('restore'),
                    ),
                    DialogButton(
                      label: status.ownSourceCount > 0
                          ? 'Add the household sources to mine'
                          : 'Copy the household sources',
                      busy: _saving == 'copy',
                      onPressed: busy ? null : () => _confirm('copy'),
                    ),
                    cancel,
                  ],
                );
              }
            }
            return Column(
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
                if (body != null) ...[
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
                ],
                const SizedBox(height: 24),
                buttons ??
                    (snapshot.hasError
                        ? cancel
                        : const Padding(
                            padding: EdgeInsets.only(bottom: 8),
                            child: CircularProgressIndicator(),
                          )),
              ],
            );
          },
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
    required this.releaseCheck,
    this.serverName,
    this.serverHost,
  });

  final Future<void> Function(Uri url) onOpenLink;
  final WebBuildUpdate webBuildUpdate;
  final ReleaseCheck releaseCheck;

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
    unawaited(widget.releaseCheck.refresh());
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
          _ReleaseCheckSettings(
            check: widget.releaseCheck,
            sharedWithServer: serverName != null,
            onOpenLink: widget.onOpenLink,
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

/// The part of About that turns the check for new releases on and shows
/// what it found, as the web's (`src/components/ReleaseCheck.tsx`).
class _ReleaseCheckSettings extends StatefulWidget {
  const _ReleaseCheckSettings({
    required this.check,
    required this.sharedWithServer,
    required this.onOpenLink,
  });

  final ReleaseCheck check;

  /// Whether the setting is the server's, and so everyone's on it.
  final bool sharedWithServer;
  final Future<void> Function(Uri url) onOpenLink;

  @override
  State<_ReleaseCheckSettings> createState() => _ReleaseCheckSettingsState();
}

class _ReleaseCheckSettingsState extends State<_ReleaseCheckSettings> {
  bool _busy = false;

  /// Shown here, since a toast behind the dialog would go unseen.
  String? _error;

  Future<void> _run(Future<String?> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await action();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<String?> _checkNow() async => await widget.check.checkNow()
      ? null
      : "Couldn't get the latest release from GitHub.";

  // Turning it on looks at once, so the user sees that it works.
  Future<String?> _setEnabled(bool enabled) async {
    try {
      await widget.check.setEnabled(enabled);
    } catch (error) {
      debugPrint('Changing the release check failed: $error');
      return "Couldn't reach the server, so this wasn't changed.";
    }
    return enabled ? _checkNow() : null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final small = TextStyle(fontSize: 11, color: palette.textSecondary);
    return ListenableBuilder(
      listenable: widget.check,
      builder: (context, _) {
        final check = widget.check;
        final available = check.available;
        final checkedAt = check.checkedAt;
        final error = _error;
        final checked = checkedAt == null
            ? 'Not checked yet'
            : 'Last checked '
                  '${MaterialLocalizations.of(context).formatShortDate(checkedAt)}'
                  '${check.upToDate ? ' · Up to date' : ''}';
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: palette.surfaceMuted,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (available != null) ...[
                DialogButton(
                  label: 'MyTV $available is available',
                  primary: true,
                  onPressed: () => widget.onOpenLink(myTvLatestReleaseUrl),
                ),
                const SizedBox(height: 12),
              ],
              MergeSemantics(
                child: Semantics(
                  toggled: check.enabled,
                  enabled: !_busy,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _busy
                        ? null
                        : () => _run(() => _setEnabled(!check.enabled)),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Check for New Releases',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: palette.textStrong,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        _Toggle(value: check.enabled, enabled: !_busy),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Asks GitHub about once a week'
                '${widget.sharedWithServer ? ', for everyone on this server' : ''}. '
                'GitHub sees your internet address, but nothing about your '
                'shows.',
                style: small,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(child: Text(checked, style: small)),
                  TextButton(
                    onPressed: _busy ? null : () => _run(_checkNow),
                    style: TextButton.styleFrom(
                      foregroundColor: palette.accent,
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                      textStyle: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: Text(_busy ? 'Checking…' : 'Check Now'),
                  ),
                ],
              ),
              if (error != null)
                Text(
                  error,
                  style: TextStyle(fontSize: 11, color: palette.danger),
                ),
            ],
          ),
        );
      },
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
