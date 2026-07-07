import 'package:flutter/material.dart';

import 'session_models.dart';

class ProfileSetupContent extends StatelessWidget {
  const ProfileSetupContent({
    super.key,
    required this.session,
    required this.serverUrlController,
    required this.useMdnsDiscovery,
    required this.savingConfig,
    required this.onProfileSelected,
    required this.onCreateProfile,
    required this.onUseMdnsDiscoveryChanged,
    required this.onConnectToServer,
  });

  final SessionBootstrapResult session;
  final TextEditingController serverUrlController;
  final bool useMdnsDiscovery;
  final bool savingConfig;
  final ValueChanged<String> onProfileSelected;
  final VoidCallback onCreateProfile;
  final ValueChanged<bool> onUseMdnsDiscoveryChanged;
  final VoidCallback onConnectToServer;

  @override
  Widget build(BuildContext context) {
    final connectedToServer = session.instanceId.isNotEmpty;
    final profiles = _uniqueProfilesById(session.profiles);
    final duplicateNames = _duplicateProfileNames(profiles);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: ListView(
          shrinkWrap: true,
          children: [
            Icon(
              Icons.person_outline,
              size: 56,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              "Who's watching?",
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              connectedToServer
                  ? 'Choose a server profile or create one from this device.'
                  : 'Create a local profile or connect to a household server.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 28),
            if (connectedToServer && profiles.isNotEmpty) ...[
              Text(
                'Select Profile',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              for (final profile in profiles)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton.icon(
                    onPressed: () => onProfileSelected(profile.id),
                    icon: const Icon(Icons.person_outline),
                    label: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(_profileLabel(profile, duplicateNames)),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
            ],
            FilledButton.icon(
              onPressed: onCreateProfile,
              icon: const Icon(Icons.person_add_alt_1),
              label: Text(
                connectedToServer
                    ? 'Create New Server Profile'
                    : 'Create Local Profile',
              ),
            ),
            const SizedBox(height: 28),
            Text(
              'Household Server',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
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
              subtitle: const Text(
                'Uses the configured .local server name for now; discovered-server browsing can be added later.',
              ),
              value: useMdnsDiscovery,
              onChanged: onUseMdnsDiscoveryChanged,
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: savingConfig ? null : onConnectToServer,
              icon: const Icon(Icons.link),
              label: Text(savingConfig ? 'Connecting...' : 'Connect to Server'),
            ),
          ],
        ),
      ),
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
}
