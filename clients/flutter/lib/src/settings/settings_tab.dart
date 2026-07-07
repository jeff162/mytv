import 'package:flutter/material.dart';

import '../home/home_snapshot.dart';
import '../session/session_models.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    required this.data,
    required this.activeProfileId,
    required this.serverUrlController,
    required this.tmdbApiKeyController,
    required this.tmdbWatchRegionController,
    required this.useMdnsDiscovery,
    required this.useHouseholdSources,
    required this.savingConfig,
    required this.isResettingDevice,
    required this.isSyncing,
    required this.onActiveProfileChanged,
    required this.onCreateLocalProfile,
    required this.onRenameLocalProfile,
    required this.onDeleteLocalProfile,
    required this.onUseMdnsDiscoveryChanged,
    required this.onUseHouseholdSourcesChanged,
    required this.onSaveConfig,
    required this.onClearTmdbApiKey,
    required this.onResetDeviceData,
    required this.onManualSync,
  });

  final HomeSnapshot data;
  final String? activeProfileId;
  final TextEditingController serverUrlController;
  final TextEditingController tmdbApiKeyController;
  final TextEditingController tmdbWatchRegionController;
  final bool useMdnsDiscovery;
  final bool useHouseholdSources;
  final bool savingConfig;
  final bool isResettingDevice;
  final bool isSyncing;
  final ValueChanged<String?> onActiveProfileChanged;
  final VoidCallback onCreateLocalProfile;
  final VoidCallback onRenameLocalProfile;
  final VoidCallback onDeleteLocalProfile;
  final ValueChanged<bool> onUseMdnsDiscoveryChanged;
  final ValueChanged<bool> onUseHouseholdSourcesChanged;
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
    final profiles = _uniqueProfilesById(session.profiles);
    final duplicateNames = _duplicateProfileNames(profiles);
    final selectedProfileId = _selectedProfileId(
      profiles: profiles,
      activeProfileId: activeProfileId,
      sessionActiveProfileId: session.activeProfileId,
    );

    return ListView(
      children: [
        const Text(
          'SQLite local-first layer is initialized for shows/sources/recommendations/contacts.',
        ),
        const SizedBox(height: 16),
        Text('Shows: ${counts.shows}'),
        Text('Sources: ${counts.sources}'),
        Text('Source mode: $sourcesMode'),
        Text('Recommendations: ${counts.recommendations}'),
        Text('Contacts: ${counts.contacts}'),
        Text('Queued Operations: ${counts.queuedOperations}'),
        const SizedBox(height: 24),
        const Text(
          'Session Bootstrap',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text('Auth required: ${session.authorizationRequired ? 'yes' : 'no'}'),
        Text('Account: ${session.accountId}'),
        if (session.instanceId.isNotEmpty)
          Text('Server instance: ${session.instanceId}'),
        if (session.mdnsName != null && session.mdnsName!.isNotEmpty)
          Text('mDNS name: ${session.mdnsName}'),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: selectedProfileId,
                decoration: const InputDecoration(
                  labelText: 'Active Profile',
                  border: OutlineInputBorder(),
                ),
                items: profiles
                    .map(
                      (profile) => DropdownMenuItem<String>(
                        value: profile.id,
                        child: Text(
                          _profileLabel(profile, duplicateNames),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: onActiveProfileChanged,
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              onPressed: onCreateLocalProfile,
              icon: const Icon(Icons.person_add_alt_1),
              tooltip: usingLocalProfiles
                  ? 'Create local profile'
                  : 'Create server profile from this device',
            ),
            const SizedBox(width: 8),
            PopupMenuButton<String>(
              enabled: usingLocalProfiles,
              onSelected: (value) {
                if (value == 'rename') {
                  onRenameLocalProfile();
                }
                if (value == 'delete') {
                  onDeleteLocalProfile();
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem<String>(
                  value: 'rename',
                  child: Text('Rename profile'),
                ),
                PopupMenuItem<String>(
                  value: 'delete',
                  child: Text('Delete profile'),
                ),
              ],
            ),
          ],
        ),
        if (usingLocalProfiles)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Offline mode: profiles are stored on this device.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Server mode: profile list comes from household server settings.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 24),
        const Text(
          'Client Configuration',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          'Device settings are the primary runtime source. .env is only a development fallback.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: serverUrlController,
          decoration: const InputDecoration(
            labelText: 'Server Base URL',
            hintText: 'http://mytv.local:3000',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Use mDNS discovery'),
          value: useMdnsDiscovery,
          onChanged: onUseMdnsDiscoveryChanged,
        ),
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
        TextField(
          controller: tmdbApiKeyController,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'TMDB API Key (optional)',
            border: OutlineInputBorder(),
          ),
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
          child: Text(savingConfig ? 'Saving...' : 'Save Device Settings'),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: savingConfig ? null : onClearTmdbApiKey,
          icon: const Icon(Icons.delete_outline),
          label: const Text('Remove Stored TMDB Key'),
        ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: (savingConfig || isResettingDevice)
              ? null
              : onResetDeviceData,
          icon: const Icon(Icons.restart_alt),
          label: Text(isResettingDevice ? 'Resetting...' : 'Reset Device Data'),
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

  List<AppProfile> _uniqueProfilesById(List<AppProfile> profiles) {
    final seen = <String>{};
    return [
      for (final profile in profiles)
        if (seen.add(profile.id)) profile,
    ];
  }

  Set<String> _duplicateProfileNames(List<AppProfile> profiles) {
    final counts = <String, int>{};
    for (final profile in profiles) {
      final key = profile.name.trim().toLowerCase();
      counts[key] = (counts[key] ?? 0) + 1;
    }

    return {
      for (final entry in counts.entries)
        if (entry.value > 1) entry.key,
    };
  }

  String _profileLabel(AppProfile profile, Set<String> duplicateNames) {
    if (!duplicateNames.contains(profile.name.trim().toLowerCase())) {
      return profile.name;
    }

    final qualifier = profile.originKind == 'device'
        ? (profile.originDeviceName?.trim().isNotEmpty == true
              ? profile.originDeviceName!.trim()
              : 'Device profile')
        : 'Server';
    return '${profile.name} - $qualifier';
  }

  String? _selectedProfileId({
    required List<AppProfile> profiles,
    required String? activeProfileId,
    required String? sessionActiveProfileId,
  }) {
    final candidate = activeProfileId ?? sessionActiveProfileId;
    if (candidate == null) return null;

    final matches = profiles.where((profile) => profile.id == candidate);
    return matches.length == 1 ? candidate : null;
  }
}
