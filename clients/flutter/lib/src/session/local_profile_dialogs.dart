// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../theme/mytv_theme.dart';
import 'profile_avatar.dart';
import 'session_models.dart';

enum ProfileAddChoiceType { createNew, connectExisting }

enum ProfileChooserActionType { select, add, edit }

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

/// The chooser marks a profile that is not on the server: "Device only", or
/// "Waiting to join" for one that joins the next time the server is
/// reached. A household profile has no mark.
Future<ProfileChooserAction?> showProfileChooserDialog({
  required BuildContext context,
  required List<AppProfile> profiles,
  required String? activeProfileId,
  Set<String> deviceOnlyProfileIds = const <String>{},
  Set<String> waitingToJoinProfileIds = const <String>{},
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
                  status: waitingToJoinProfileIds.contains(profile.id)
                      ? 'Waiting to join'
                      : deviceOnlyProfileIds.contains(profile.id)
                      ? 'Device only'
                      : null,
                  selected: profile.id == activeProfileId,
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

class _ProfileChoiceCard extends StatelessWidget {
  const _ProfileChoiceCard({
    required this.profile,
    required this.label,
    required this.status,
    required this.selected,
    required this.onSelect,
    required this.onEdit,
  });

  final AppProfile profile;
  final String label;
  final String? status;
  final bool selected;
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
                ProfileAvatar(profile: profile, size: 56),
                const SizedBox(height: 12),
                Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                if (status case final status?)
                  Text(
                    status,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: MyTvPalette.of(context).textTertiary,
                    ),
                  ),
              ],
            ),
          ),
        ),
        // Every profile can be edited, as on the web; the editor works out
        // what the profile allows.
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

/// Add Profile: create a new profile, or add one of the server's that this
/// device does not hold yet. [profiles] are the server's profiles not on
/// this device; offline ([connected] false) none can be added, since adding
/// one loads it from the server.
Future<ProfileAddChoice?> showServerProfileAddDialog({
  required BuildContext context,
  required List<AppProfile> profiles,
  required String serverName,
  required bool connected,
}) {
  final uniqueProfiles = _uniqueProfilesById(profiles);
  final duplicateNames = _duplicateProfileNames(uniqueProfiles);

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
                  onTap: () => Navigator.of(
                    context,
                  ).pop(const ProfileAddChoice.createNew()),
                ),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    'Add a profile from $serverName',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                if (!connected)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      "Can't reach $serverName right now. Try again when "
                      "it's available.",
                    ),
                  )
                else if (uniqueProfiles.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      "Every profile on $serverName is already on this "
                      'device.',
                    ),
                  )
                else
                  for (final profile in uniqueProfiles)
                    ListTile(
                      leading: ProfileAvatar(profile: profile, size: 32),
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

/// Confirms removing [profileName] from this device. [serverName] is null
/// for a profile only on this device, which removing deletes; otherwise
/// its data stays on the server. [unsentChanges] are changes not yet sent
/// to the server, which are sent first if it can be reached.
Future<bool> confirmRemoveProfileDialog({
  required BuildContext context,
  required String profileName,
  String? serverName,
  int unsentChanges = 0,
}) async {
  final String message;
  if (serverName == null) {
    message =
        'Delete "$profileName" and its shows from this device? It isn\'t on '
        "a server, so this can't be undone.";
  } else {
    final unsent = unsentChanges == 0
        ? ''
        : ' ${unsentChanges == 1 ? '1 change' : '$unsentChanges changes'} '
              "haven't been sent to $serverName yet. They're sent first if "
              "$serverName can be reached, and lost if it can't.";
    message =
        'Remove "$profileName" from this device? It stays on $serverName, '
        'and Add Profile brings it back.$unsent';
  }
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: Text(serverName == null ? 'Delete Profile' : 'Remove Profile'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(serverName == null ? 'Delete' : 'Remove'),
          ),
        ],
      );
    },
  );

  return confirmed == true;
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
