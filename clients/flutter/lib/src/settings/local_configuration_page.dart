// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../discovery/server_discovery_service.dart';
import '../home/home_snapshot.dart';
import '../home/page_header.dart';
import '../session/session_models.dart';
import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';

/// This device's own settings: server connection, device name, TMDB key,
/// sync, and what the local database holds. The web has no equivalent,
/// because these belong to the installed app; the page follows the look of
/// the web's other Settings utilities.
class LocalConfigurationPage extends StatelessWidget {
  const LocalConfigurationPage({
    super.key,
    required this.data,
    required this.serverUrlController,
    required this.deviceNameController,
    required this.tmdbApiKeyController,
    required this.tmdbWatchRegionController,
    required this.discoveredServers,
    required this.discoveringServers,
    required this.savingConfig,
    required this.isSyncing,
    required this.onServerSelected,
    required this.onRefreshServers,
    required this.onSaveConfig,
    required this.onClearTmdbApiKey,
    required this.onFetchTmdbKeyFromServer,
    required this.onManualSync,
  });

  final HomeSnapshot data;
  final TextEditingController serverUrlController;
  final TextEditingController deviceNameController;
  final TextEditingController tmdbApiKeyController;
  final TextEditingController tmdbWatchRegionController;
  final List<DiscoveredServer> discoveredServers;
  final bool discoveringServers;
  final bool savingConfig;
  final bool isSyncing;
  final ValueChanged<DiscoveredServer> onServerSelected;
  final VoidCallback onRefreshServers;
  final VoidCallback onSaveConfig;
  final VoidCallback onClearTmdbApiKey;
  final VoidCallback onFetchTmdbKeyFromServer;
  final VoidCallback onManualSync;

  @override
  Widget build(BuildContext context) {
    final session = data.session;
    final rejectedSyncReport = data.rejectedSyncReport;

    return UtilityPage(
      title: 'Local Configuration',
      subtitle: 'Settings for this device',
      children: [
        UtilitySection(
          icon: Icons.dns_outlined,
          title: 'Server',
          children: [
            _ServerConfiguration(
              session: session,
              serverUrlController: serverUrlController,
              discoveredServers: discoveredServers,
              discoveringServers: discoveringServers,
              savingConfig: savingConfig,
              onServerSelected: onServerSelected,
              onRefreshServers: onRefreshServers,
              onSaveConfig: onSaveConfig,
            ),
          ],
        ),
        UtilitySection(
          icon: Icons.tune,
          title: 'Configuration',
          children: [
            const FieldLabel('Device Name'),
            TextField(
              controller: deviceNameController,
              style: _fieldText(context),
              decoration: myTvInputDecoration(context, hint: 'Kitchen tablet'),
            ),
            const SizedBox(height: 16),
            const FieldLabel('TMDB API Key (optional)'),
            _TmdbApiKeyField(
              controller: tmdbApiKeyController,
              savingConfig: savingConfig,
              canFetchFromServer: session.canProvideTmdbKey,
              onClearTmdbApiKey: onClearTmdbApiKey,
              onFetchFromServer: onFetchTmdbKeyFromServer,
            ),
            const SizedBox(height: 16),
            const FieldLabel('TMDB Watch Region'),
            TextField(
              controller: tmdbWatchRegionController,
              style: _fieldText(context),
              decoration: myTvInputDecoration(context, hint: 'US'),
            ),
            const SizedBox(height: 24),
            WideButton(
              label: savingConfig ? 'Saving...' : 'Save Settings',
              primary: true,
              busy: savingConfig,
              onPressed: savingConfig ? null : onSaveConfig,
            ),
          ],
        ),
        UtilitySection(
          icon: Icons.sync,
          title: 'Sync',
          description:
              'Scheduled tasks (sync, date-rollover, TMDB refresh) run automatically when the app is opened.',
          children: [
            WideButton(
              icon: Icons.sync,
              label: isSyncing ? 'Syncing...' : 'Manual Sync',
              busy: isSyncing,
              onPressed: isSyncing ? null : onManualSync,
            ),
            if (rejectedSyncReport != null) ...[
              const SizedBox(height: 16),
              _RejectedSyncReportNotice(report: rejectedSyncReport),
            ],
          ],
        ),
        UtilitySection(
          icon: Icons.bug_report_outlined,
          title: 'Debug Status',
          iconBackground: MyTvPalette.of(context).surfaceMuted,
          iconColor: MyTvPalette.of(context).textMedium,
          description:
              'SQLite local-first layer is initialized for shows/sources/recommendations/contacts.',
          children: [_DebugStatus(data: data)],
        ),
      ],
    );
  }
}

TextStyle _fieldText(BuildContext context) =>
    TextStyle(fontSize: 16, color: MyTvPalette.of(context).text);

/// What the local database holds and which server session this device has,
/// as label and value rows in a white card.
class _DebugStatus extends StatelessWidget {
  const _DebugStatus({required this.data});

  final HomeSnapshot data;

  @override
  Widget build(BuildContext context) {
    final counts = data.counts;
    final session = data.session;
    final connected = session.instanceId.isNotEmpty;
    final mdnsName = session.mdnsName;
    final sourcesMode = !connected
        ? 'Local device sources'
        : (data.useHouseholdSources
              ? 'Household shared sources'
              : 'Server per-profile sources');
    final palette = MyTvPalette.of(context);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.borderStrong),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          children: [
            _StatusRow('Shows', '${counts.shows}'),
            _StatusRow('Sources', '${counts.sources}'),
            _StatusRow('Source mode', sourcesMode),
            _StatusRow('Recommendations', '${counts.recommendations}'),
            _StatusRow('Contacts', '${counts.contacts}'),
            _StatusRow('Queued operations', '${counts.queuedOperations}'),
            Divider(height: 16, color: palette.border),
            _StatusRow('Account', session.accountId),
            if (connected) _StatusRow('Server', session.serverName),
            if (connected) _StatusRow('Server instance', session.instanceId),
            if (mdnsName != null && mdnsName.isNotEmpty)
              _StatusRow('mDNS name', mdnsName),
          ],
        ),
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 14, color: palette.textSecondary),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: SelectableText(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: palette.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The web's red notice colors (`bg-red-50 border-red-200`), with a title
/// and the details of the rejection.
class _RejectedSyncReportNotice extends StatelessWidget {
  const _RejectedSyncReportNotice({required this.report});

  final RejectedSyncReport report;

  @override
  Widget build(BuildContext context) {
    final countLabel = report.count == 1
        ? '1 local change'
        : '${report.count} local changes';
    final verb = report.count == 1 ? 'was' : 'were';
    final detail = report.detail;
    final palette = MyTvPalette.of(context);
    final body = TextStyle(fontSize: 14, color: palette.danger);
    final small = TextStyle(fontSize: 12, color: palette.danger);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.dangerTint,
        border: Border.all(color: palette.dangerBorder),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.sync_problem, size: 20, color: palette.danger),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    'Local changes not applied',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: palette.danger,
                    ),
                  ),
                  Text(
                    '$countLabel $verb rejected during sync. The local database was refreshed from the server.',
                    style: body,
                  ),
                  if (detail != null && detail.isNotEmpty)
                    Text(detail, style: body),
                  if (report.at case final at?)
                    Text(
                      'Last rejection: ${_formatLocalDateTime(context, at)}',
                      style: small,
                    ),
                  Text(report.reason, style: small),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TmdbApiKeyField extends StatefulWidget {
  const _TmdbApiKeyField({
    required this.controller,
    required this.savingConfig,
    required this.canFetchFromServer,
    required this.onClearTmdbApiKey,
    required this.onFetchFromServer,
  });

  final TextEditingController controller;
  final bool savingConfig;
  final bool canFetchFromServer;
  final VoidCallback onClearTmdbApiKey;
  final VoidCallback onFetchFromServer;

  @override
  State<_TmdbApiKeyField> createState() => _TmdbApiKeyFieldState();
}

class _TmdbApiKeyFieldState extends State<_TmdbApiKeyField> {
  bool _showApiKey = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(covariant _TmdbApiKeyField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_handleControllerChanged);
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChanged);
    super.dispose();
  }

  void _handleControllerChanged() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final hasKey = widget.controller.text.trim().isNotEmpty;
    final iconColor = MyTvPalette.of(context).textTertiary;

    return TextField(
      controller: widget.controller,
      obscureText: !_showApiKey,
      style: _fieldText(context),
      decoration: myTvInputDecoration(
        context,
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              onPressed: hasKey
                  ? () {
                      setState(() {
                        _showApiKey = !_showApiKey;
                      });
                    }
                  : null,
              icon: Icon(_showApiKey ? Icons.visibility_off : Icons.visibility),
              iconSize: 18,
              color: iconColor,
              tooltip: _showApiKey ? 'Hide TMDB API key' : 'Show TMDB API key',
            ),
            if (hasKey)
              IconButton(
                onPressed: widget.savingConfig
                    ? null
                    : widget.onClearTmdbApiKey,
                icon: const Icon(Icons.delete_outline),
                iconSize: 18,
                color: iconColor,
                tooltip: 'Remove stored TMDB key',
              ),
            if (widget.canFetchFromServer)
              IconButton(
                onPressed: widget.savingConfig
                    ? null
                    : widget.onFetchFromServer,
                icon: const Icon(Icons.cloud_download_outlined),
                iconSize: 18,
                color: iconColor,
                tooltip: hasKey
                    ? 'Replace TMDB key from server'
                    : 'Fetch TMDB key from server',
              ),
          ],
        ),
      ),
    );
  }
}

class _ServerConfiguration extends StatelessWidget {
  const _ServerConfiguration({
    required this.session,
    required this.serverUrlController,
    required this.discoveredServers,
    required this.discoveringServers,
    required this.savingConfig,
    required this.onServerSelected,
    required this.onRefreshServers,
    required this.onSaveConfig,
  });

  final SessionBootstrapResult session;
  final TextEditingController serverUrlController;
  final List<DiscoveredServer> discoveredServers;
  final bool discoveringServers;
  final bool savingConfig;
  final ValueChanged<DiscoveredServer> onServerSelected;
  final VoidCallback onRefreshServers;
  final VoidCallback onSaveConfig;

  @override
  Widget build(BuildContext context) {
    final configuredUrl = serverUrlController.text.trim();
    final connected = session.instanceId.isNotEmpty;
    final palette = MyTvPalette.of(context);
    final serverLabel = connected
        ? 'Connected to: ${session.serverName}'
        : configuredUrl.isEmpty
        ? 'No server configured'
        : 'Configured server: $configuredUrl';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          serverLabel,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: palette.textStrong,
          ),
        ),
        if (connected && configuredUrl.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              configuredUrl,
              style: TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                color: palette.textSecondary,
              ),
            ),
          ),
        const SizedBox(height: 16),
        if (ServerDiscoveryService.supported) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  discoveringServers
                      ? 'Looking for MyTV servers on this network...'
                      : discoveredServers.isEmpty
                      ? 'No MyTV servers discovered yet.'
                      : 'Discovered MyTV servers',
                  style: TextStyle(fontSize: 12, color: palette.textSecondary),
                ),
              ),
              PageIconButton.outlined(
                icon: Icons.refresh,
                tooltip: 'Scan for servers',
                busy: discoveringServers,
                onPressed: discoveringServers ? null : onRefreshServers,
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final server in discoveredServers) ...[
            _DiscoveredServerTile(
              server: server,
              onTap: savingConfig ? null : () => onServerSelected(server),
            ),
            const SizedBox(height: 8),
          ],
        ],
        const SizedBox(height: 4),
        WideButton(
          icon: Icons.edit_location_alt_outlined,
          label: configuredUrl.isEmpty
              ? 'Enter Server Address'
              : 'Change Manually',
          onPressed: savingConfig
              ? null
              : () => _showManualServerDialog(context),
        ),
      ],
    );
  }

  Future<void> _showManualServerDialog(BuildContext context) async {
    final shouldSave = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black54,
      builder: (context) =>
          _ManualServerDialog(controller: serverUrlController),
    );

    if (shouldSave == true) {
      onSaveConfig();
    }
  }
}

/// A server found on the network, as a white row the user taps to connect.
class _DiscoveredServerTile extends StatelessWidget {
  const _DiscoveredServerTile({required this.server, required this.onTap});

  final DiscoveredServer server;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: palette.borderStrong),
    );
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: palette.surface,
        shape: shape,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: palette.accentTint,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.dns_outlined,
                    size: 18,
                    color: palette.onAccentTint,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        server.serverName,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: palette.text,
                        ),
                      ),
                      Text(
                        server.displayHost,
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: palette.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ManualServerDialog extends StatelessWidget {
  const _ManualServerDialog({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return WebDialogCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Server Address',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: MyTvPalette.of(context).text,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.url,
            style: _fieldText(context),
            decoration: myTvInputDecoration(
              context,
              hint: 'http://mytv.local:3000',
            ),
            onSubmitted: (_) => Navigator.of(context).pop(true),
          ),
          const SizedBox(height: 24),
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: DialogButton(
                  label: 'Cancel',
                  onPressed: () => Navigator.of(context).pop(false),
                ),
              ),
              Expanded(
                child: DialogButton(
                  label: 'Save',
                  primary: true,
                  onPressed: () => Navigator.of(context).pop(true),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _formatLocalDateTime(BuildContext context, int epochMs) {
  final local = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final localizations = MaterialLocalizations.of(context);
  return '${localizations.formatMediumDate(local)} '
      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}
