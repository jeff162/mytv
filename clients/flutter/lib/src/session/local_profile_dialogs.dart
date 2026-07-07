import 'package:flutter/material.dart';

import 'session_models.dart';

enum ProfileAddChoiceType { createNew, connectExisting }

class ProfileAddChoice {
  const ProfileAddChoice.createNew()
    : type = ProfileAddChoiceType.createNew,
      profile = null;

  const ProfileAddChoice.connectExisting(this.profile)
    : type = ProfileAddChoiceType.connectExisting;

  final ProfileAddChoiceType type;
  final AppProfile? profile;
}

Future<String?> showCreateLocalProfileDialog({required BuildContext context}) {
  return _showLocalProfileNameDialog(
    context: context,
    title: 'Create Profile',
    actionLabel: 'Create',
    initialName: '',
  );
}

Future<String?> showRenameLocalProfileDialog({
  required BuildContext context,
  required String currentName,
}) {
  return _showLocalProfileNameDialog(
    context: context,
    title: 'Rename Local Profile',
    actionLabel: 'Save',
    initialName: currentName,
  );
}

Future<ProfileAddChoice?> showServerProfileAddDialog({
  required BuildContext context,
  required List<AppProfile> profiles,
  required String? activeProfileId,
}) {
  final uniqueProfiles = _uniqueProfilesById(profiles);
  final duplicateNames = _duplicateProfileNames(uniqueProfiles);
  final connectableProfiles = uniqueProfiles
      .where((profile) => profile.id != activeProfileId)
      .toList();

  return showDialog<ProfileAddChoice>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Add Profile'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  leading: const Icon(Icons.person_add_alt_1),
                  title: const Text('Create new profile'),
                  subtitle: const Text(
                    'Add a new server-visible profile from this device.',
                  ),
                  onTap: () => Navigator.of(
                    context,
                  ).pop(const ProfileAddChoice.createNew()),
                ),
                const Divider(),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    'Connect to existing profile',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                if (connectableProfiles.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No other server profiles are available.'),
                  )
                else
                  for (final profile in connectableProfiles)
                    ListTile(
                      leading: const Icon(Icons.person_outline),
                      title: Text(_profileLabel(profile, duplicateNames)),
                      onTap: () => Navigator.of(
                        context,
                      ).pop(ProfileAddChoice.connectExisting(profile)),
                    ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ],
      );
    },
  );
}

Future<bool> confirmDeleteLocalProfileDialog({
  required BuildContext context,
  required String profileName,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Delete Local Profile'),
        content: Text('Delete "$profileName" from this device?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      );
    },
  );

  return confirmed == true;
}

Future<String?> _showLocalProfileNameDialog({
  required BuildContext context,
  required String title,
  required String actionLabel,
  required String initialName,
}) async {
  final nameController = TextEditingController(text: initialName);

  final name = await showDialog<String>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: Text(title),
        content: TextField(
          controller: nameController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Profile name',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final name = nameController.text.trim();
              if (name.isEmpty) {
                return;
              }

              Navigator.of(context).pop(name);
            },
            child: Text(actionLabel),
          ),
        ],
      );
    },
  );

  Future<void>.delayed(const Duration(milliseconds: 300), () {
    nameController.dispose();
  });

  return name;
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
