// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import 'session_models.dart';

enum ProfileAddChoiceType { createNew, connectExisting }

enum ProfileEditActionType { save, delete, addToServer }

enum ProfileChooserActionType { select, add, edit }

class ProfileEditAction {
  const ProfileEditAction.save(this.name) : type = ProfileEditActionType.save;

  const ProfileEditAction.delete()
    : type = ProfileEditActionType.delete,
      name = null;

  const ProfileEditAction.addToServer()
    : type = ProfileEditActionType.addToServer,
      name = null;

  final ProfileEditActionType type;
  final String? name;
}

class ProfileChooserAction {
  const ProfileChooserAction.select(this.profile)
    : type = ProfileChooserActionType.select;

  const ProfileChooserAction.edit(this.profile)
    : type = ProfileChooserActionType.edit;

  const ProfileChooserAction.add()
    : type = ProfileChooserActionType.add,
      profile = null;

  final ProfileChooserActionType type;
  final AppProfile? profile;
}

class ProfileAddChoice {
  const ProfileAddChoice.createNew()
    : type = ProfileAddChoiceType.createNew,
      profile = null;

  const ProfileAddChoice.connectExisting(this.profile)
    : type = ProfileAddChoiceType.connectExisting;

  final ProfileAddChoiceType type;
  final AppProfile? profile;
}

Future<ProfileChooserAction?> showProfileChooserDialog({
  required BuildContext context,
  required List<AppProfile> profiles,
  required String? activeProfileId,
  required bool Function(AppProfile profile) canEditProfile,
}) {
  final uniqueProfiles = _uniqueProfilesById(profiles);
  final duplicateNames = _duplicateProfileNames(uniqueProfiles);

  return showDialog<ProfileChooserAction>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Select Profile'),
        content: SizedBox(
          width: 360,
          child: GridView.count(
            shrinkWrap: true,
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            children: [
              for (final profile in uniqueProfiles)
                _ProfileChoiceCard(
                  profile: profile,
                  label: _profileLabel(profile, duplicateNames),
                  selected: profile.id == activeProfileId,
                  canEdit: canEditProfile(profile),
                  onSelect: () => Navigator.of(
                    context,
                  ).pop(ProfileChooserAction.select(profile)),
                  onEdit: () => Navigator.of(
                    context,
                  ).pop(ProfileChooserAction.edit(profile)),
                ),
              _AddProfileCard(
                onTap: () =>
                    Navigator.of(context).pop(const ProfileChooserAction.add()),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<String?> showCreateLocalProfileDialog({required BuildContext context}) {
  return _showLocalProfileNameDialog(
    context: context,
    title: 'Create Profile',
    actionLabel: 'Create',
    initialName: '',
  ).then((action) => action?.name);
}

class _ProfileChoiceCard extends StatelessWidget {
  const _ProfileChoiceCard({
    required this.profile,
    required this.label,
    required this.selected,
    required this.canEdit,
    required this.onSelect,
    required this.onEdit,
  });

  final AppProfile profile;
  final String label;
  final bool selected;
  final bool canEdit;
  final VoidCallback onSelect;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: OutlinedButton(
            onPressed: onSelect,
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              side: BorderSide(
                color: selected
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).dividerColor,
                width: selected ? 2 : 1,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CircleAvatar(
                  radius: 28,
                  child: Text(
                    _profileInitials(profile.name),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        ),
        if (canEdit)
          Positioned(
            right: -4,
            top: -4,
            child: IconButton.filledTonal(
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined, size: 16),
              tooltip: 'Edit profile',
            ),
          ),
      ],
    );
  }
}

class _AddProfileCard extends StatelessWidget {
  const _AddProfileCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        side: BorderSide(
          color: Theme.of(context).dividerColor,
          style: BorderStyle.solid,
        ),
      ),
      child: const Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.add, size: 28),
          SizedBox(height: 12),
          Text('Add Profile', style: TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}

/// [serverName] is the connected server, if any; with one, the dialog
/// offers to add this device-only profile to it.
Future<ProfileEditAction?> showRenameLocalProfileDialog({
  required BuildContext context,
  required String currentName,
  String? serverName,
}) {
  return _showLocalProfileNameDialog(
    context: context,
    title: 'Rename Local Profile',
    actionLabel: 'Save',
    initialName: currentName,
    allowDelete: true,
    addToServerName: serverName,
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

Future<ProfileEditAction?> _showLocalProfileNameDialog({
  required BuildContext context,
  required String title,
  required String actionLabel,
  required String initialName,
  bool allowDelete = false,
  String? addToServerName,
}) async {
  final nameController = TextEditingController(text: initialName);

  final action = await showDialog<ProfileEditAction>(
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

              Navigator.of(context).pop(ProfileEditAction.save(name));
            },
            child: Text(actionLabel),
          ),
          if (addToServerName != null)
            TextButton.icon(
              onPressed: () => Navigator.of(
                context,
              ).pop(const ProfileEditAction.addToServer()),
              icon: const Icon(Icons.cloud_upload_outlined),
              label: Text('Add to $addToServerName'),
            ),
          if (allowDelete)
            TextButton.icon(
              onPressed: () =>
                  Navigator.of(context).pop(const ProfileEditAction.delete()),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete Profile'),
            ),
        ],
      );
    },
  );

  Future<void>.delayed(const Duration(milliseconds: 300), () {
    nameController.dispose();
  });

  return action;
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
  final qualifier = profile.originKind == 'device'
      ? (profile.originDeviceName?.trim().isNotEmpty == true
            ? profile.originDeviceName!.trim()
            : 'Device profile')
      : 'Server';
  return '${profile.name} - $qualifier';
}

String? _profileOriginLabel(AppProfile profile) {
  if (profile.originKind != 'device') return null;
  final deviceName = profile.originDeviceName?.trim();
  if (deviceName == null || deviceName.isEmpty) return 'Device profile';
  return deviceName;
}

String _profileInitials(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  final first = parts.first[0];
  final second = parts.length > 1 ? parts.last[0] : '';
  return (first + second).toUpperCase();
}
