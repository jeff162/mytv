import 'package:flutter/material.dart';

import '../discovery/server_discovery_service.dart';
import '../home/home_snapshot.dart';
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
    required this.savingConfig,
    required this.isResettingDevice,
    required this.isSyncing,
    required this.onUseHouseholdSourcesChanged,
    required this.onServerSelected,
    required this.onRefreshServers,
    required this.onSaveConfig,
    required this.onClearTmdbApiKey,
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
  final bool savingConfig;
  final bool isResettingDevice;
  final bool isSyncing;
  final ValueChanged<bool> onUseHouseholdSourcesChanged;
  final ValueChanged<DiscoveredServer> onServerSelected;
  final VoidCallback onRefreshServers;
  final VoidCallback onSaveConfig;
  final VoidCallback onClearTmdbApiKey;
  final VoidCallback onResetDeviceData;
  final VoidCallback onManualSync;

  @override
  Widget build(BuildContext context) {
    final counts = data.counts;
    final session = data.session;
    final usingLocalProfiles = session.instanceId.isEmpty;
    final householdSourcesAvailable =
        !usingLocalProfiles &&
        session.accountSettings.householdAvailable &&
        session.accountSettings.householdSources;
    final sourcesMode = usingLocalProfiles
        ? 'Local device sources'
        : (useHouseholdSources
              ? 'Household shared sources'
              : 'Server per-profile sources');

    return ListView(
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
                Text(
                  'Auth required: ${session.authorizationRequired ? 'yes' : 'no'}',
                ),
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
        const SizedBox(height: 24),
        if (householdSourcesAvailable)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Use Household Sources'),
            subtitle: const Text(
              'Share this device source list with the household server and use the shared source list here.',
            ),
            value: useHouseholdSources,
            onChanged: onUseHouseholdSourcesChanged,
          ),
        const SizedBox(height: 12),
        _TmdbApiKeyField(
          controller: tmdbApiKeyController,
          savingConfig: savingConfig,
          onClearTmdbApiKey: onClearTmdbApiKey,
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
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: (savingConfig || isResettingDevice)
              ? null
              : onResetDeviceData,
          icon: const Icon(Icons.restart_alt),
          label: Text(isResettingDevice ? 'Clearing...' : 'Clear Device Data'),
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
      ],
    );
  }
}

class _TmdbApiKeyField extends StatefulWidget {
  const _TmdbApiKeyField({
    required this.controller,
    required this.savingConfig,
    required this.onClearTmdbApiKey,
  });

  final TextEditingController controller;
  final bool savingConfig;
  final VoidCallback onClearTmdbApiKey;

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
