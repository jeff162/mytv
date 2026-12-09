// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../discovery/server_discovery_service.dart';
import '../generated/certificate_panel_text.dart';
import '../server/manual_server_dialog.dart';
import 'session_models.dart';

class ProfileSetupContent extends StatelessWidget {
  const ProfileSetupContent({
    super.key,
    required this.session,
    required this.serverUrlController,
    required this.deviceNameController,
    required this.discoveredServers,
    required this.discoveringServers,
    required this.savingConfig,
    required this.onProfileSelected,
    required this.onCreateProfile,
    required this.onAddProfile,
    required this.onServerSelected,
    required this.onRefreshServers,
    required this.onConnectToServer,
    this.onOpenCertificatePanel,
  });

  final SessionBootstrapResult session;
  final TextEditingController serverUrlController;
  final TextEditingController deviceNameController;
  final List<DiscoveredServer> discoveredServers;
  final bool discoveringServers;
  final bool savingConfig;
  final ValueChanged<String> onProfileSelected;
  final VoidCallback onCreateProfile;

  /// Add Profile, for a device with profiles of its own: create one or add
  /// one of the server's.
  final VoidCallback onAddProfile;
  final ValueChanged<DiscoveredServer> onServerSelected;
  final VoidCallback onRefreshServers;
  final VoidCallback onConnectToServer;

  /// Opens the panel for installing the server's certificate, before the
  /// web build is installed from its HTTPS address. Null hides the link.
  final VoidCallback? onOpenCertificatePanel;

  // A profile is chosen or created only once the device has a name, because
  // the name is what tells this device apart in the household's list and on
  // the profiles made here. There is no default to fall back on.
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: deviceNameController,
      builder: (context, _) =>
          _build(context, named: deviceNameController.text.trim().isNotEmpty),
    );
  }

  Widget _build(BuildContext context, {required bool named}) {
    final connectedToServer = session.instanceId.isNotEmpty;
    // A device with profiles of its own lists only those, as its chooser
    // does, and adds others through Add Profile. A device with none is
    // being set up, and lists the server's: choosing one adds it.
    final hasOwnProfiles = session.profiles.isNotEmpty;
    final profiles = _uniqueProfilesById(
      hasOwnProfiles ? session.profiles : session.serverProfiles,
    );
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
            // A quiet link, since it is used once per device and should not
            // compete with choosing a profile, but near the top, where a
            // phone shows it without scrolling: a web build installed before
            // the certificate is trusted has no icon on an iPhone.
            if (onOpenCertificatePanel case final onOpenCertificatePanel?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Center(
                  child: TextButton(
                    onPressed: onOpenCertificatePanel,
                    child: const Text(
                      CertificatePanelText.link,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 24),
            TextField(
              controller: deviceNameController,
              decoration: const InputDecoration(
                labelText: 'Device Name',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              hasOwnProfiles
                  ? 'Choose a profile on this device or add another.'
                  : connectedToServer
                  ? 'Choose an existing profile from ${session.serverName} or create a new profile.'
                  : 'Create a new profile or connect to a server to select an existing profile.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 28),
            Text(
              connectedToServer ? session.serverName : 'Server Connection',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            if (connectedToServer)
              Text(
                'Profile list from ${session.serverName}',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else if (!ServerDiscoveryService.supported)
              Text(
                'Enter the server address to connect.',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      discoveringServers
                          ? 'Looking for MyTV servers on this network...'
                          : discoveredServers.isEmpty
                          ? 'No MyTV servers discovered yet.'
                          : 'Select an existing server or enter an address manually',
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
                    onPressed: savingConfig
                        ? null
                        : () => onServerSelected(server),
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
                label: const Text('Enter Server Address'),
              ),
            ],
            if (connectedToServer || hasOwnProfiles) ...[
              const SizedBox(height: 20),
              if (profiles.isNotEmpty) ...[
                for (final profile in profiles)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton.icon(
                      onPressed: named
                          ? () => onProfileSelected(profile.id)
                          : null,
                      icon: const Icon(Icons.person_outline),
                      label: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(_profileLabel(profile, duplicateNames)),
                      ),
                    ),
                  ),
              ] else
                Text(
                  'No profiles are available on this server yet.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
            const SizedBox(height: 12),
            if (hasOwnProfiles)
              FilledButton.icon(
                onPressed: named ? onAddProfile : null,
                icon: const Icon(Icons.person_add_alt_1),
                label: const Text('Add Profile'),
              )
            else
              FilledButton.icon(
                onPressed: named ? onCreateProfile : null,
                icon: const Icon(Icons.person_add_alt_1),
                label: const Text('Create Profile'),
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
    final origin = _profileOriginLabel(profile);
    if (origin != null) {
      return '${profile.name} - $origin';
    }

    if (!duplicateNames.contains(profile.name.trim().toLowerCase())) {
      return profile.name;
    }

    return '${profile.name} - Server';
  }

  String? _profileOriginLabel(AppProfile profile) {
    if (profile.originKind != 'device') return null;
    final deviceName = profile.originDeviceName?.trim();
    if (deviceName == null || deviceName.isEmpty) return 'Device profile';
    return deviceName;
  }

  Future<void> _showManualServerDialog(BuildContext context) async {
    final address = await showManualServerDialog(
      context,
      initialAddress: serverUrlController.text,
    );

    if (address != null) {
      serverUrlController.text = address;
      onConnectToServer();
    }
  }
}
