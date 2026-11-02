// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../discovery/server_discovery_service.dart';
import '../home/home_snapshot.dart';
import '../legal/mytv_legal.dart';
import '../session/session_models.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    required this.data,
    required this.serverUrlController,
    required this.deviceNameController,
    required this.tmdbApiKeyController,
    required this.tmdbWatchRegionController,
    required this.discoveredServers,
    required this.discoveringServers,
    required this.useHouseholdSources,
    required this.searchForMatchesWhenAddingShows,
    required this.savingConfig,
    required this.isResettingDevice,
    required this.isSyncing,
    required this.onUseHouseholdSourcesChanged,
    required this.onSearchForMatchesWhenAddingShowsChanged,
    required this.onServerSelected,
    required this.onRefreshServers,
    required this.onSaveConfig,
    required this.onClearTmdbApiKey,
    required this.onFetchTmdbKeyFromServer,
    required this.onResetDeviceData,
    required this.onManualSync,
  });

  final HomeSnapshot data;
  final TextEditingController serverUrlController;
  final TextEditingController deviceNameController;
  final TextEditingController tmdbApiKeyController;
  final TextEditingController tmdbWatchRegionController;
  final List<DiscoveredServer> discoveredServers;
  final bool discoveringServers;
  final bool useHouseholdSources;
  final bool searchForMatchesWhenAddingShows;
  final bool savingConfig;
  final bool isResettingDevice;
  final bool isSyncing;
  final ValueChanged<bool> onUseHouseholdSourcesChanged;
  final ValueChanged<bool> onSearchForMatchesWhenAddingShowsChanged;
  final ValueChanged<DiscoveredServer> onServerSelected;
  final VoidCallback onRefreshServers;
  final VoidCallback onSaveConfig;
  final VoidCallback onClearTmdbApiKey;
  final VoidCallback onFetchTmdbKeyFromServer;
  final VoidCallback onResetDeviceData;
  final VoidCallback onManualSync;

  @override
  Widget build(BuildContext context) {
    final session = data.session;
    final usingLocalProfiles = session.instanceId.isEmpty;
    final householdSourcesAvailable =
        !usingLocalProfiles && session.accountSettings.householdSources;

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        const _SectionTitle('App Settings'),
        _SettingsGroup(
          children: [
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              secondary: const Icon(Icons.auto_awesome),
              title: const Text('Search for Matches When Adding Shows'),
              value: searchForMatchesWhenAddingShows,
              onChanged: onSearchForMatchesWhenAddingShowsChanged,
            ),
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              secondary: const Icon(Icons.home_outlined),
              title: const Text('Household Sources'),
              subtitle: householdSourcesAvailable
                  ? const Text('Use the shared household source list here.')
                  : const Text(
                      'Available when connected to a household server.',
                    ),
              value: householdSourcesAvailable && useHouseholdSources,
              onChanged: householdSourcesAvailable
                  ? onUseHouseholdSourcesChanged
                  : null,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Disabling show search will use manual entry by default. Household Sources shares one source list across the household when both the server and this device opt in.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 28),
        const _SectionTitle('Utilities'),
        _UtilityButton(
          icon: Icons.wifi_tethering,
          label: 'Local Configuration',
          onTap: () => _pushUtility(
            context,
            _NetworkConfigurationPage(
              data: data,
              serverUrlController: serverUrlController,
              deviceNameController: deviceNameController,
              tmdbApiKeyController: tmdbApiKeyController,
              tmdbWatchRegionController: tmdbWatchRegionController,
              discoveredServers: discoveredServers,
              discoveringServers: discoveringServers,
              savingConfig: savingConfig,
              isResettingDevice: isResettingDevice,
              isSyncing: isSyncing,
              onServerSelected: onServerSelected,
              onRefreshServers: onRefreshServers,
              onSaveConfig: onSaveConfig,
              onClearTmdbApiKey: onClearTmdbApiKey,
              onFetchTmdbKeyFromServer: onFetchTmdbKeyFromServer,
              onResetDeviceData: onResetDeviceData,
              onManualSync: onManualSync,
            ),
          ),
        ),
        const SizedBox(height: 12),
        _UtilityButton(
          icon: Icons.sensors,
          label: 'Manage Sources',
          onTap: () => _pushUtility(
            context,
            _SimpleUtilityPage(
              title: 'Manage Sources',
              icon: Icons.sensors,
              children: [
                Text(
                  'Sources are currently managed from the Library tab in the Flutter app.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Text('Sources: ${data.counts.sources}'),
                const SizedBox(height: 8),
                Text(
                  'This utility page is reserved for matching the server version source manager.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _UtilityButton(
          icon: Icons.storage_outlined,
          label: 'Manage Data',
          onTap: () => _pushUtility(
            context,
            _SimpleUtilityPage(
              title: 'Manage Data',
              icon: Icons.storage_outlined,
              children: [
                Text(
                  'Import and export tools from the server version still need their Flutter equivalents.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  onPressed: (savingConfig || isResettingDevice)
                      ? null
                      : onResetDeviceData,
                  icon: const Icon(Icons.restart_alt),
                  label: Text(
                    isResettingDevice ? 'Clearing...' : 'Clear Device Data',
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 28),
        Center(
          child: TextButton.icon(
            onPressed: () => _showMyTvAboutDialog(context, session),
            icon: const Icon(Icons.info_outline),
            label: const Text('About'),
          ),
        ),
      ],
    );
  }

  void _pushUtility(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  Future<void> _showMyTvAboutDialog(
    BuildContext context,
    SessionBootstrapResult session,
  ) {
    return showDialog<void>(
      context: context,
      builder: (context) => _MyTvAboutDialog(session: session),
    );
  }
}

class _MyTvAboutDialog extends StatelessWidget {
  const _MyTvAboutDialog({required this.session});

  final SessionBootstrapResult session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 390),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colorScheme.primary,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: colorScheme.primary.withValues(alpha: 0.25),
                      blurRadius: 14,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: const Padding(
                  padding: EdgeInsets.all(14),
                  child: Icon(Icons.tv_outlined, color: Colors.white, size: 30),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'MyTV Tracker',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Flutter version',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                myTvDisplayVersion,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 2),
              // Shown even without a stamp, so a launch that skipped the npm
              // wrapper reads as unstamped rather than as a missing line.
              SelectableText(
                myTvBuildStamp.isNotEmpty
                    ? 'Build $myTvBuildStamp'
                    : 'Build: unstamped (dev)',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontFamily: 'monospace',
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 22),
              Text(
                '© 2026 Jeffrey Orlin',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Licensed under $myTvLicenseName',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              Text.rich(
                TextSpan(
                  text: 'This product uses the ',
                  children: [
                    TextSpan(
                      text: 'TMDB',
                      style: TextStyle(
                        decoration: TextDecoration.underline,
                        color: colorScheme.primary,
                      ),
                    ),
                    const TextSpan(
                      text: ' API but is not endorsed or certified by TMDB.',
                    ),
                  ],
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 22),
              FilledButton.tonalIcon(
                onPressed: () => showLicensePage(
                  context: context,
                  applicationName: 'MyTV Tracker',
                  applicationVersion: myTvDisplayVersion,
                  applicationLegalese: myTvApplicationLegalese,
                ),
                icon: const Icon(Icons.article_outlined),
                label: const Text('View licenses'),
              ),
              const SizedBox(height: 14),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NetworkConfigurationPage extends StatelessWidget {
  const _NetworkConfigurationPage({
    required this.data,
    required this.serverUrlController,
    required this.deviceNameController,
    required this.tmdbApiKeyController,
    required this.tmdbWatchRegionController,
    required this.discoveredServers,
    required this.discoveringServers,
    required this.savingConfig,
    required this.isResettingDevice,
    required this.isSyncing,
    required this.onServerSelected,
    required this.onRefreshServers,
    required this.onSaveConfig,
    required this.onClearTmdbApiKey,
    required this.onFetchTmdbKeyFromServer,
    required this.onResetDeviceData,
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
  final bool isResettingDevice;
  final bool isSyncing;
  final ValueChanged<DiscoveredServer> onServerSelected;
  final VoidCallback onRefreshServers;
  final VoidCallback onSaveConfig;
  final VoidCallback onClearTmdbApiKey;
  final VoidCallback onFetchTmdbKeyFromServer;
  final VoidCallback onResetDeviceData;
  final VoidCallback onManualSync;

  @override
  Widget build(BuildContext context) {
    final counts = data.counts;
    final session = data.session;
    final sourcesMode = session.instanceId.isEmpty
        ? 'Local device sources'
        : (data.useHouseholdSources
              ? 'Household shared sources'
              : 'Server per-profile sources');

    return Scaffold(
      appBar: AppBar(title: const Text('Local Configuration')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: Theme.of(context).dividerColor),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Debug Status',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'SQLite local-first layer is initialized for shows/sources/recommendations/contacts.',
                  ),
                  const SizedBox(height: 12),
                  Text('Shows: ${counts.shows}'),
                  Text('Sources: ${counts.sources}'),
                  Text('Source mode: $sourcesMode'),
                  Text('Recommendations: ${counts.recommendations}'),
                  Text('Contacts: ${counts.contacts}'),
                  Text('Queued Operations: ${counts.queuedOperations}'),
                  const SizedBox(height: 16),
                  const Text(
                    'Session Bootstrap',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text('Account: ${session.accountId}'),
                  if (session.instanceId.isNotEmpty)
                    Text('Server: ${session.serverName}'),
                  if (session.instanceId.isNotEmpty)
                    Text('Server instance: ${session.instanceId}'),
                  if (session.mdnsName != null && session.mdnsName!.isNotEmpty)
                    Text('mDNS name: ${session.mdnsName}'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Configuration',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: deviceNameController,
            decoration: const InputDecoration(
              labelText: 'Device Name',
              hintText: 'Kitchen tablet',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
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
          const SizedBox(height: 12),
          _TmdbApiKeyField(
            controller: tmdbApiKeyController,
            savingConfig: savingConfig,
            canFetchFromServer: session.canProvideTmdbKey,
            onClearTmdbApiKey: onClearTmdbApiKey,
            onFetchFromServer: onFetchTmdbKeyFromServer,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: tmdbWatchRegionController,
            decoration: const InputDecoration(
              labelText: 'TMDB Watch Region',
              hintText: 'US',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          ElevatedButton(
            onPressed: savingConfig ? null : onSaveConfig,
            child: Text(savingConfig ? 'Saving...' : 'Save Settings'),
          ),
          const SizedBox(height: 24),
          const Text('Sync', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text(
            'Scheduled tasks (sync, date-rollover, TMDB refresh) run automatically when the app is opened.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          ElevatedButton(
            onPressed: isSyncing ? null : onManualSync,
            child: Text(isSyncing ? 'Syncing...' : 'Manual Sync'),
          ),
          if (data.rejectedSyncReport != null) ...[
            const SizedBox(height: 12),
            _RejectedSyncReportNotice(report: data.rejectedSyncReport!),
          ],
        ],
      ),
    );
  }
}

class _RejectedSyncReportNotice extends StatelessWidget {
  const _RejectedSyncReportNotice({required this.report});

  final RejectedSyncReport report;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final countLabel = report.count == 1
        ? '1 local change'
        : '${report.count} local changes';
    final verb = report.count == 1 ? 'was' : 'were';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.errorContainer.withValues(alpha: 0.35),
        border: Border.all(color: colorScheme.error.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.sync_problem, color: colorScheme.error),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Local changes not applied',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$countLabel $verb rejected during sync. The local database was refreshed from the server.',
                  ),
                  if (report.detail != null && report.detail!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(report.detail!),
                  ],
                  if (report.at case final at?) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Last rejection: ${_formatLocalDateTime(context, at)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    report.reason,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(children: children),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        label.toUpperCase(),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.bold,
          letterSpacing: 1.5,
        ),
      ),
    );
  }
}

class _UtilityButton extends StatelessWidget {
  const _UtilityButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon),
      label: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
      ),
    );
  }
}

class _SimpleUtilityPage extends StatelessWidget {
  const _SimpleUtilityPage({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Icon(icon, size: 36),
          const SizedBox(height: 16),
          ...children,
        ],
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

    return TextField(
      controller: widget.controller,
      obscureText: !_showApiKey,
      decoration: InputDecoration(
        labelText: 'TMDB API Key (optional)',
        border: const OutlineInputBorder(),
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
              tooltip: _showApiKey ? 'Hide TMDB API key' : 'Show TMDB API key',
            ),
            if (hasKey)
              IconButton(
                onPressed: widget.savingConfig
                    ? null
                    : widget.onClearTmdbApiKey,
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Remove stored TMDB key',
              ),
            if (widget.canFetchFromServer)
              IconButton(
                onPressed: widget.savingConfig
                    ? null
                    : widget.onFetchFromServer,
                icon: const Icon(Icons.cloud_download_outlined),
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
    final serverLabel = connected
        ? 'Connected to: ${session.serverName}'
        : configuredUrl.isEmpty
        ? 'No server configured'
        : 'Configured server: $configuredUrl';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(serverLabel),
        if (connected && configuredUrl.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              configuredUrl,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                discoveringServers
                    ? 'Looking for MyTV servers on this network...'
                    : discoveredServers.isEmpty
                    ? 'No MyTV servers discovered yet.'
                    : 'Discovered MyTV servers',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            IconButton(
              onPressed: discoveringServers ? null : onRefreshServers,
              icon: const Icon(Icons.refresh),
              tooltip: 'Scan for servers',
            ),
          ],
        ),
        for (final server in discoveredServers)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton.icon(
              onPressed: savingConfig ? null : () => onServerSelected(server),
              icon: const Icon(Icons.dns_outlined),
              label: Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(server.serverName),
                    Text(
                      server.displayHost,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ),
        OutlinedButton.icon(
          onPressed: savingConfig
              ? null
              : () => _showManualServerDialog(context),
          icon: const Icon(Icons.edit_location_alt_outlined),
          label: Text(
            configuredUrl.isEmpty ? 'Enter Server Address' : 'Change Manually',
          ),
        ),
      ],
    );
  }

  Future<void> _showManualServerDialog(BuildContext context) async {
    final shouldSave = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Server Address'),
          content: TextField(
            controller: serverUrlController,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Server Address',
              hintText: 'http://mytv.local:3000',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(savingConfig ? 'Saving...' : 'Save'),
            ),
          ],
        );
      },
    );

    if (shouldSave == true) {
      onSaveConfig();
    }
  }
}

String _formatLocalDateTime(BuildContext context, int epochMs) {
  final local = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final localizations = MaterialLocalizations.of(context);
  return '${localizations.formatMediumDate(local)} '
      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}
