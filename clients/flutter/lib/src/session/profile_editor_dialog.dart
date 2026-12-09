// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';
import 'profile_avatar.dart';
import 'session_models.dart';

/// What the editor's Device only switch can do for the profile being edited.
sealed class ProfileSyncSetting {
  const ProfileSyncSetting();
}

/// No household server is set up, so the profile can only be on this
/// device and there is no switch.
class NoServerSync extends ProfileSyncSetting {
  const NoServerSync();
}

/// The user chooses: a new profile, or one only on this device. Device
/// only off puts it on the server, at once when [connected], otherwise the
/// next time this device reaches the server; until then it waits to join.
class ChoosableSync extends ProfileSyncSetting {
  const ChoosableSync({
    required this.serverName,
    required this.private,
    required this.connected,
  });

  final String serverName;
  final bool private;
  final bool connected;
}

/// The profile is on the server. Making it private again would reach the
/// household's other devices, each left with its own copy, so the switch
/// is shown off and cannot be changed.
class OnServerSync extends ProfileSyncSetting {
  const OnServerSync({required this.serverName});

  final String serverName;
}

/// The editor's fields as the user left them.
class ProfileEdit {
  const ProfileEdit({
    required this.name,
    required this.initials,
    required this.color,
    required this.private,
  });

  final String name;

  /// Null takes the initials from the name.
  final String? initials;
  final String color;
  final bool private;
}

enum ProfileEditorOutcome { saved, removeRequested }

/// The profile editor, one dialog for Create and Edit, ported from the
/// web's (`LocalProfileManager.tsx`): name, initials and color with a live
/// preview of the picture, the Device only switch, and a button that asks to
/// remove the profile when [removeLabel] names it: Delete Profile for one
/// only on this device, Remove from This Device for a server profile.
///
/// [onSave] does the work and resolves to null when it is done, which
/// closes the dialog, or to a message, which the dialog shows while
/// keeping what was typed.
Future<ProfileEditorOutcome?> showProfileEditorDialog({
  required BuildContext context,
  AppProfile? profile,
  required ProfileSyncSetting sync,
  required Future<String?> Function(ProfileEdit edit) onSave,
  String? removeLabel,
}) {
  return showDialog<ProfileEditorOutcome>(
    context: context,
    barrierColor: Colors.black38,
    builder: (context) => _ProfileEditorDialog(
      profile: profile,
      sync: sync,
      onSave: onSave,
      removeLabel: removeLabel,
    ),
  );
}

class _ProfileEditorDialog extends StatefulWidget {
  const _ProfileEditorDialog({
    required this.profile,
    required this.sync,
    required this.onSave,
    required this.removeLabel,
  });

  final AppProfile? profile;
  final ProfileSyncSetting sync;
  final Future<String?> Function(ProfileEdit edit) onSave;
  final String? removeLabel;

  @override
  State<_ProfileEditorDialog> createState() => _ProfileEditorDialogState();
}

class _ProfileEditorDialogState extends State<_ProfileEditorDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.profile?.name ?? '',
  );
  late final TextEditingController _initials = TextEditingController(
    text: widget.profile?.initials ?? '',
  );
  late String _color =
      normalizeProfileColor(widget.profile?.color ?? '') ??
      (widget.profile == null ? randomProfileColor() : defaultProfileColor);
  late bool _private = switch (widget.sync) {
    NoServerSync() => true,
    ChoosableSync(:final private) => private,
    OnServerSync() => false,
  };
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // The preview follows every keystroke.
    _name.addListener(_onChanged);
    _initials.addListener(_onChanged);
  }

  @override
  void dispose() {
    _name.dispose();
    _initials.dispose();
    super.dispose();
  }

  void _onChanged() => setState(() {});

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a name.');
      return;
    }
    if (!profileInitialsFit(_initials.text)) {
      setState(() => _error = 'Initials can be at most 2 letters.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final error = await widget.onSave(
      ProfileEdit(
        name: name,
        initials: normalizeProfileInitials(_initials.text),
        color: _color,
        private: _private,
      ),
    );
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(ProfileEditorOutcome.saved);
    } else {
      setState(() {
        _saving = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final creating = widget.profile == null;
    final preview = AppProfile(
      id: '',
      name: _name.text,
      initials: normalizeProfileInitials(_initials.text),
      color: _color,
    );

    return PopScope(
      canPop: !_saving,
      child: WebDialogCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              creating ? 'New Profile' : 'Edit Profile',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: palette.text,
              ),
            ),
            const SizedBox(height: 16),
            // What the picture will look like, including the name's own
            // initials while the Initials box is empty.
            Center(
              child: ProfileAvatar(
                profile: preview,
                size: 64,
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const FieldLabel('Name'),
                      TextField(
                        controller: _name,
                        autofocus: creating,
                        enabled: !_saving,
                        textCapitalization: TextCapitalization.words,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                        decoration: myTvInputDecoration(
                          context,
                          hint: 'Name',
                          inset: true,
                        ),
                        onSubmitted: (_) => _save(),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 96,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const FieldLabel('Initials'),
                      TextField(
                        controller: _initials,
                        enabled: !_saving,
                        textAlign: TextAlign.center,
                        textCapitalization: TextCapitalization.characters,
                        maxLength: 2,
                        maxLengthEnforcement: MaxLengthEnforcement.enforced,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                        decoration: myTvInputDecoration(
                          context,
                          hint: 'Max 2',
                          inset: true,
                        ).copyWith(counterText: ''),
                        onSubmitted: (_) => _save(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final color in profileColors)
                  _ColorSwatch(
                    name: color.name,
                    color: displayColor(
                      AppProfile(id: '', name: '', color: color.hex),
                    ),
                    selected: _color == color.hex,
                    onTap: _saving
                        ? null
                        : () => setState(() => _color = color.hex),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            _PrivateRow(
              sync: widget.sync,
              private: _private,
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _private = value),
            ),
            if (_error case final error?) ...[
              const SizedBox(height: 12),
              Text(
                error,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: palette.danger),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: DialogButton(
                    label: 'Cancel',
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                ),
                Expanded(
                  child: DialogButton(
                    label: creating ? 'Create' : 'Save',
                    primary: true,
                    busy: _saving,
                    onPressed: _saving ? null : _save,
                  ),
                ),
              ],
            ),
            if (widget.removeLabel case final removeLabel?) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _saving
                    ? null
                    : () => Navigator.of(
                        context,
                      ).pop(ProfileEditorOutcome.removeRequested),
                style: TextButton.styleFrom(foregroundColor: palette.danger),
                icon: const Icon(Icons.delete_outline, size: 16),
                label: Text(
                  removeLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({
    required this.name,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final Color color;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      child: Tooltip(
        message: name,
        child: InkResponse(
          onTap: onTap,
          radius: 22,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 36,
            height: 36,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? palette.accent : Colors.transparent,
                width: 2,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: selected
                  ? const Icon(Icons.check, size: 16, color: Colors.white)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// The Device only switch and the line under it saying what the choice means.
class _PrivateRow extends StatelessWidget {
  const _PrivateRow({
    required this.sync,
    required this.private,
    required this.onChanged,
  });

  final ProfileSyncSetting sync;
  final bool private;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final noteStyle = TextStyle(
      fontSize: 12,
      height: 1.4,
      color: palette.textTertiary,
    );
    // Without a server there is nothing to choose, so only the note shows.
    if (sync is NoServerSync) {
      return Text(
        'Kept on this device. Connect to a household server to sync it.',
        style: noteStyle,
      );
    }
    final (note, enabled) = switch (sync) {
      NoServerSync() => ('', false),
      ChoosableSync(:final serverName, :final connected) => (
        private
            ? 'Local to this device. $serverName gets the profile name and '
                  'initials for household sharing, the shows are kept local. '
                  'Use Export Data in Settings to save a copy.'
            : connected
            ? 'Synced with $serverName. Can be managed from a web page and '
                  'the server acts as a backup copy.'
            : 'Joins $serverName the next time this device reaches it, so '
                  "other devices in the household can use it. Until then it's "
                  'kept on this device.',
        true,
      ),
      OnServerSync(:final serverName) => (
        "On $serverName. A profile on the server can't be made device-only yet.",
        false,
      ),
    };
    final changed = enabled ? onChanged : null;
    return MergeSemantics(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: changed == null ? null : () => changed(!private),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Device only',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: palette.textStrong,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(note, style: noteStyle),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Switch.adaptive(value: private, onChanged: changed),
            ],
          ),
        ),
      ),
    );
  }
}
