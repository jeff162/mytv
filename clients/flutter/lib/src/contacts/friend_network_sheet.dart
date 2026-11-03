// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../home/page_header.dart';
import '../local/local_models.dart';
import '../recommendations/import_ui.dart';
import '../recommendations/share_bundle.dart';
import '../recommendations/share_import_service.dart';
import '../theme/message_box.dart';
import '../theme/mytv_theme.dart';
import '../theme/tap_twice_delete_button.dart';

/// A friend to add, from the Add Friend form.
class FriendDraft {
  const FriendDraft({
    required this.name,
    required this.friendProfileId,
    required this.secret,
  });

  final String name;
  final String? friendProfileId;
  final String? secret;
}

typedef FriendNetworkData = ({
  List<LocalContact> contacts,
  List<LocalRecommendation> recommendations,
});

/// Opens Friend Network, the port of the web `ContactSheet`: this profile's
/// invite details, then the friends list with add, rename and delete.
///
/// The sheet reloads through [loadData] after each change, because it stays
/// open while the home screen refreshes underneath it.
Future<void> showFriendNetworkSheet({
  required BuildContext context,
  required String? profileId,
  required String profileName,
  required Future<String?> Function() loadShareSecret,
  required Future<FriendNetworkData> Function() loadData,
  required Future<void> Function(FriendDraft draft) onAddFriend,
  required Future<void> Function(LocalContact contact, String name)
  onRenameFriend,
  required Future<void> Function(LocalContact contact) onDeleteFriend,
  required Future<ShareImportCheck> Function(ShareEnvelope envelope)
  checkShareCode,
  required Future<int> Function(ShareImportPreview preview) importShareCode,
  FriendDraft? initialDraft,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => FriendNetworkSheet(
      profileId: profileId,
      profileName: profileName,
      loadShareSecret: loadShareSecret,
      loadData: loadData,
      onAddFriend: onAddFriend,
      onRenameFriend: onRenameFriend,
      onDeleteFriend: onDeleteFriend,
      checkShareCode: checkShareCode,
      importShareCode: importShareCode,
      initialDraft: initialDraft,
    ),
  );
}

/// Names to offer in the Add Friend form, like the server's
/// `GET /api/contacts/suggestions`: everyone named as a recommender (a
/// recommender field can list several, separated by commas) who is not
/// already a friend, compared ignoring case, sorted.
List<String> friendNameSuggestions(
  List<LocalRecommendation> recommendations,
  List<LocalContact> contacts,
) {
  final existing = {
    for (final contact in contacts) contact.name.trim().toLowerCase(),
  };
  final suggestions = <String>{};
  for (final recommendation in recommendations) {
    for (final name in (recommendation.recommender ?? '').split(',')) {
      final trimmed = name.trim();
      if (trimmed.isNotEmpty && !existing.contains(trimmed.toLowerCase())) {
        suggestions.add(trimmed);
      }
    }
  }
  return suggestions.toList()..sort();
}

class FriendNetworkSheet extends StatefulWidget {
  const FriendNetworkSheet({
    super.key,
    required this.profileId,
    required this.profileName,
    required this.loadShareSecret,
    required this.loadData,
    required this.onAddFriend,
    required this.onRenameFriend,
    required this.onDeleteFriend,
    required this.checkShareCode,
    required this.importShareCode,
    this.initialDraft,
  });

  final String? profileId;
  final String profileName;
  final Future<String?> Function() loadShareSecret;
  final Future<FriendNetworkData> Function() loadData;
  final Future<void> Function(FriendDraft draft) onAddFriend;
  final Future<void> Function(LocalContact contact, String name) onRenameFriend;
  final Future<void> Function(LocalContact contact) onDeleteFriend;
  final Future<ShareImportCheck> Function(ShareEnvelope envelope)
  checkShareCode;

  /// Returns how many recommendations were added.
  final Future<int> Function(ShareImportPreview preview) importShareCode;

  /// Opens with the Add Friend form filled in, as the web does when an
  /// invite is pasted on the Recs page or an unknown friend sends a code.
  final FriendDraft? initialDraft;

  @override
  State<FriendNetworkSheet> createState() => _FriendNetworkSheetState();
}

enum _CopyTarget { invite, profileId, secret }

class _FriendNetworkSheetState extends State<FriendNetworkSheet> {
  FriendNetworkData? _data;

  /// Null until loaded, which keeps the invite buttons disabled, as on the
  /// web. Stays null for a profile with no secret yet.
  String? _secret;

  _CopyTarget? _copied;
  Timer? _copiedTimer;

  bool _adding = false;
  bool _saving = false;
  String? _error;
  final _nameController = TextEditingController();
  final _profileIdController = TextEditingController();
  final _secretController = TextEditingController();
  final _addFormKey = GlobalKey();

  String? _editingId;
  final _editController = TextEditingController();

  bool _importing = false;
  bool _importBusy = false;
  String? _importError;
  ShareImportPreview? _preview;
  final _importController = TextEditingController();

  /// The web's success line under the header, shown for three seconds.
  String? _successMessage;
  Timer? _successTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
    unawaited(_loadSecret());
    _nameController.addListener(_onNameChanged);
    _importController.addListener(_onNameChanged);
    final draft = widget.initialDraft;
    if (draft != null) {
      _fillAddForm(draft);
      _adding = true;
    }
  }

  @override
  void dispose() {
    _successTimer?.cancel();
    _importController.dispose();
    _copiedTimer?.cancel();
    _nameController.dispose();
    _profileIdController.dispose();
    _secretController.dispose();
    _editController.dispose();
    super.dispose();
  }

  // Rebuilds so Save Friend and Import enable once something is typed.
  void _onNameChanged() => setState(() {});

  void _fillAddForm(FriendDraft draft) {
    _nameController.text = draft.name;
    _profileIdController.text = draft.friendProfileId ?? '';
    _secretController.text = draft.secret ?? '';
  }

  void _openImportForm() {
    setState(() {
      _importing = true;
      _adding = false;
      _importError = null;
    });
  }

  void _closeImportForm() {
    setState(() {
      _importing = false;
      _importController.clear();
      _preview = null;
      _importError = null;
    });
  }

  /// The web's sheet import: an invite fills in Add Friend; a recommendation
  /// code shows a preview, and a second press imports it.
  Future<void> _submitImport() async {
    final preview = _preview;
    if (preview != null) {
      await _confirmImport(preview);
      return;
    }
    final text = _importController.text.trim();
    if (text.isEmpty) return;
    setState(() => _importError = null);

    switch (readImportedBundle(text)) {
      case UnreadableBundle():
        setState(() => _importError = 'No valid MyTV bundle found.');
      case BackupBundle():
        setState(() => _importError = backupImportMessage);
      case FriendInviteBundle(:final name, :final profileId, :final secret):
        _closeImportForm();
        _fillAddForm(
          FriendDraft(name: name, friendProfileId: profileId, secret: secret),
        );
        _openAddForm();
      case ShareCodeBundle(:final envelope):
        setState(() => _importBusy = true);
        try {
          final check = await widget.checkShareCode(envelope);
          if (!mounted) return;
          switch (check) {
            case UnknownSender():
              if (await confirmAddUnknownSender(context, check)) {
                // The pasted code stays, so it can be imported once the
                // friend is added.
                setState(() => _importing = false);
                _fillAddForm(
                  FriendDraft(
                    name: check.name,
                    friendProfileId: check.profileId,
                    secret: null,
                  ),
                );
                _openAddForm();
              }
            case SecretMismatch():
              setState(
                () => _importError =
                    'Failed to import file: $secretMismatchMessage',
              );
            case ShareImportPreview():
              setState(() => _preview = check);
          }
        } catch (e) {
          if (mounted) setState(() => _importError = 'Failed to import file');
        } finally {
          if (mounted) setState(() => _importBusy = false);
        }
    }
  }

  Future<void> _confirmImport(ShareImportPreview preview) async {
    setState(() => _importBusy = true);
    try {
      final count = await widget.importShareCode(preview);
      if (!mounted) return;
      _closeImportForm();
      _successTimer?.cancel();
      setState(
        () => _successMessage =
            'Successfully imported $count show${count == 1 ? '' : 's'} from '
            '${preview.from}!',
      );
      _successTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _successMessage = null);
      });
    } catch (e) {
      if (mounted) setState(() => _importError = 'Failed to commit import.');
    } finally {
      if (mounted) setState(() => _importBusy = false);
    }
  }

  Future<void> _reload() async {
    final data = await widget.loadData();
    if (!mounted) return;
    setState(() {
      // The server lists friends by name, in plain byte order.
      _data = (
        contacts: [...data.contacts]..sort((a, b) => a.name.compareTo(b.name)),
        recommendations: data.recommendations,
      );
    });
  }

  Future<void> _loadSecret() async {
    final secret = await widget.loadShareSecret();
    if (mounted) setState(() => _secret = secret);
  }

  Future<void> _copy(String text, _CopyTarget target) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copied = target);
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = null);
    });
  }

  void _openAddForm() {
    setState(() {
      _adding = true;
      _importing = false;
      _error = null;
    });
    // The web scrolls the form into view once it has opened.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final formContext = _addFormKey.currentContext;
      if (formContext != null) {
        unawaited(
          Scrollable.ensureVisible(
            formContext,
            duration: const Duration(milliseconds: 300),
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ),
        );
      }
    });
  }

  void _closeAddForm() {
    setState(() {
      _adding = false;
      _error = null;
      _nameController.clear();
      _profileIdController.clear();
      _secretController.clear();
    });
  }

  /// The web's rules: a profile cannot add itself; the same friend with the
  /// same secret is refused; the same friend with a new secret replaces the
  /// old entry.
  Future<void> _saveFriend() async {
    final contacts = _data?.contacts ?? const <LocalContact>[];
    final name = _nameController.text.trim();
    final friendProfileId = _profileIdController.text.trim();
    final secret = _secretController.text.trim();
    if (name.isEmpty) return;

    if (friendProfileId.isNotEmpty && friendProfileId == widget.profileId) {
      setState(
        () => _error = 'You cannot add yourself to your friend network.',
      );
      return;
    }
    final existing = friendProfileId.isEmpty
        ? null
        : contacts
              .where((contact) => contact.friendProfileId == friendProfileId)
              .firstOrNull;
    if (existing != null && (existing.secret ?? '').trim() == secret) {
      setState(
        () => _error = '${existing.name} is already in your Friend Network!',
      );
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (existing != null) await widget.onDeleteFriend(existing);
      await widget.onAddFriend(
        FriendDraft(
          name: name,
          friendProfileId: friendProfileId.isEmpty ? null : friendProfileId,
          secret: secret.isEmpty ? null : secret,
        ),
      );
      if (!mounted) return;
      _closeAddForm();
    } catch (e) {
      if (mounted) setState(() => _error = 'Failed to add friend');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    await _reload();
  }

  void _beginRename(LocalContact contact) {
    setState(() {
      _editingId = contact.id;
      _editController.text = contact.name;
    });
  }

  void _cancelRename() => setState(() => _editingId = null);

  Future<void> _commitRename(LocalContact contact) async {
    final name = _editController.text.trim();
    if (name.isEmpty || name == contact.name) {
      _cancelRename();
      return;
    }
    try {
      await widget.onRenameFriend(contact, name);
      if (mounted) _cancelRename();
    } catch (e) {
      if (mounted) setState(() => _error = 'Failed to rename friend');
    }
    await _reload();
  }

  Future<void> _delete(LocalContact contact) async {
    await widget.onDeleteFriend(contact);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // Tailwind `sm` breakpoint: below it the web's sheet sits at the bottom.
    final isPhone = size.width < 640;

    return Dialog(
      alignment: isPhone ? Alignment.bottomCenter : Alignment.center,
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 24,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: MyTvColors.zinc200),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 512,
          maxHeight: size.height * .85,
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The web's sheet header also has the profile button; it is
              // left out here, because switching profile under an open sheet
              // would leave it listing the previous profile's friends.
              PageHeader(
                title: 'Friend Network',
                subtitle: 'Connect to share recommendations',
                trailing: IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(
                    Icons.close,
                    size: 20,
                    color: MyTvColors.zinc400,
                  ),
                ),
              ),
              if (_successMessage != null) ...[
                MessageBox(message: _successMessage!, isError: false),
                const SizedBox(height: 16),
              ],
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildConnectionInfo(),
                      const SizedBox(height: 32),
                      _buildFriends(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConnectionInfo() {
    final secret = _secret;
    final profileId = widget.profileId;
    final canInvite = secret != null && profileId != null;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: MyTvColors.indigo50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MyTvColors.indigo100),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SectionLabel(
              icon: Icons.info_outline,
              text: 'YOUR CONNECTION INFO',
              color: MyTvColors.indigo600,
            ),
            const SizedBox(height: 12),
            const Text(
              'Give these to a friend so they can add you as a trusted source.',
              style: TextStyle(
                fontSize: 12,
                height: 1.625,
                color: MyTvColors.zinc600,
              ),
            ),
            const SizedBox(height: 16),
            _InviteButton(
              copied: _copied == _CopyTarget.invite,
              onPressed: canInvite
                  ? () => _copy(
                      buildFriendInvite(
                        name: widget.profileName,
                        profileId: profileId,
                        secret: secret,
                      ),
                      _CopyTarget.invite,
                    )
                  : null,
            ),
            const SizedBox(height: 24),
            _CopyField(
              label: 'YOUR PROFILE ID',
              value: profileId ?? '',
              copied: _copied == _CopyTarget.profileId,
              onCopy: profileId == null
                  ? null
                  : () => _copy(profileId, _CopyTarget.profileId),
            ),
            const SizedBox(height: 12),
            _CopyField(
              label: 'YOUR SHARED SECRET',
              value: secret ?? '',
              spaced: true,
              copied: _copied == _CopyTarget.secret,
              onCopy: secret == null
                  ? null
                  : () => _copy(secret, _CopyTarget.secret),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFriends() {
    final data = _data;
    final contacts = data?.contacts ?? const <LocalContact>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _SectionLabel(
                icon: Icons.people_outline,
                text: 'YOUR FRIENDS (${contacts.length})',
                color: MyTvColors.zinc400,
              ),
            ),
            if (!_adding && !_importing) ...[
              _HeaderTextButton(
                icon: Icons.content_paste,
                label: 'IMPORT',
                onPressed: _openImportForm,
              ),
              const SizedBox(width: 8),
              _HeaderTextButton(
                icon: Icons.person_add_alt,
                label: 'ADD FRIEND',
                onPressed: _openAddForm,
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        if (_importing) ...[_buildImportForm(), const SizedBox(height: 24)],
        if (_adding) ...[
          _buildAddForm(
            friendNameSuggestions(data?.recommendations ?? const [], contacts),
          ),
          const SizedBox(height: 24),
        ],
        // Rename errors show here when the add form is closed.
        if (!_adding && _error != null) ...[
          MessageBox(message: _error!, isError: true),
          const SizedBox(height: 8),
        ],
        if (data != null && contacts.isEmpty && !_adding)
          const _EmptyFriends()
        else
          for (final (index, contact) in contacts.indexed) ...[
            if (index > 0) const SizedBox(height: 8),
            _editingId == contact.id
                ? _buildRenameRow(contact)
                : _FriendRow(
                    key: ValueKey(contact.id),
                    contact: contact,
                    onRename: () => _beginRename(contact),
                    onDelete: () => unawaited(_delete(contact)),
                  ),
          ],
      ],
    );
  }

  Widget _buildImportForm() {
    final preview = _preview;
    final canSubmit =
        !_importBusy &&
        (preview != null || _importController.text.trim().isNotEmpty);
    final submitLabel = preview == null
        ? (_importBusy ? 'Checking...' : 'Import')
        : (_importBusy ? 'Saving...' : 'Confirm Import');

    return DecoratedBox(
      decoration: BoxDecoration(
        color: MyTvColors.indigo50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MyTvColors.indigo100),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            if (_importError != null)
              MessageBox(message: _importError!, isError: true),
            if (preview == null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  const Text(
                    'PASTE BUNDLE',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.9,
                      color: MyTvColors.indigo600,
                    ),
                  ),
                  SizedBox(
                    height: 96,
                    child: TextField(
                      controller: _importController,
                      autofocus: true,
                      expands: true,
                      maxLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      style: const TextStyle(
                        fontSize: 16,
                        fontFamily: 'monospace',
                        color: MyTvColors.zinc900,
                      ),
                      decoration: importTextBoxDecoration(
                        'Paste recommend/invite bundle here...',
                      ),
                    ),
                  ),
                ],
              )
            else
              _ImportPreviewCard(preview: preview),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: _FormButton(
                    label: 'Cancel',
                    background: MyTvColors.zinc200,
                    foreground: MyTvColors.zinc600,
                    onPressed: _closeImportForm,
                  ),
                ),
                Expanded(
                  child: _FormButton(
                    label: submitLabel,
                    background: MyTvColors.indigo600,
                    foreground: Colors.white,
                    onPressed: canSubmit
                        ? () => unawaited(_submitImport())
                        : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAddForm(List<String> suggestions) {
    return DecoratedBox(
      key: _addFormKey,
      decoration: BoxDecoration(
        color: MyTvColors.zinc50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MyTvColors.zinc200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null) ...[
              MessageBox(message: _error!, isError: true),
              const SizedBox(height: 16),
            ],
            const _FieldLabel(text: "FRIEND'S NAME"),
            const SizedBox(height: 4),
            _FormField(
              controller: _nameController,
              hint: 'e.g. Charlie',
              autofocus: true,
            ),
            if (suggestions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final suggestion in suggestions)
                    _SuggestionChip(
                      label: suggestion,
                      onTap: () => _nameController.text = suggestion,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            const _FieldLabel(text: "FRIEND'S PROFILE ID", optional: true),
            const SizedBox(height: 4),
            _FormField(
              controller: _profileIdController,
              hint: 'Paste ID here if they use MyTV',
              monospace: true,
            ),
            const SizedBox(height: 16),
            const _FieldLabel(text: 'SHARED SECRET', optional: true),
            const SizedBox(height: 4),
            _FormField(
              controller: _secretController,
              hint: 'Paste Secret here if they use MyTV',
              monospace: true,
              spaced: true,
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: _closeAddForm,
                    style: TextButton.styleFrom(
                      foregroundColor: MyTvColors.zinc500,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _SaveFriendButton(
                    saving: _saving,
                    onPressed: _saving || _nameController.text.trim().isEmpty
                        ? null
                        : () => unawaited(_saveFriend()),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRenameRow(LocalContact contact) {
    return _FriendRowFrame(
      key: ValueKey(contact.id),
      children: [
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _cancelRename,
            },
            child: TextField(
              controller: _editController,
              autofocus: true,
              onSubmitted: (_) => unawaited(_commitRename(contact)),
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: MyTvColors.zinc900,
              ),
              decoration: InputDecoration(
                isDense: true,
                hintText: "Friend's name",
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 6,
                ),
                enabledBorder: _inputBorder(MyTvColors.indigo200),
                focusedBorder: _inputBorder(MyTvColors.indigo500, width: 2),
              ),
            ),
          ),
        ),
        _RowIconButton(
          icon: Icons.check,
          tooltip: 'Save',
          color: MyTvColors.indigo600,
          onPressed: () => unawaited(_commitRename(contact)),
        ),
        _RowIconButton(
          icon: Icons.close,
          tooltip: 'Cancel',
          color: MyTvColors.zinc400,
          onPressed: _cancelRename,
        ),
      ],
    );
  }
}

OutlineInputBorder _inputBorder(Color color, {double width = 1}) {
  return OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: BorderSide(color: color, width: width),
  );
}

/// The web's `bg-indigo-600 shadow-lg shadow-indigo-500/20` button, faded
/// to half when disabled (`disabled:opacity-50`).
class _SaveFriendButton extends StatelessWidget {
  const _SaveFriendButton({required this.saving, required this.onPressed});

  final bool saving;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null ? 0.5 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: MyTvColors.indigo500.withValues(alpha: 0.2),
              offset: const Offset(0, 10),
              blurRadius: 15,
              spreadRadius: -3,
            ),
          ],
        ),
        child: Material(
          color: MyTvColors.indigo600,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                saving ? 'Adding...' : 'Save Friend',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The web's preview of a recommendation code before importing it.
class _ImportPreviewCard extends StatelessWidget {
  const _ImportPreviewCard({required this.preview});

  final ShareImportPreview preview;

  static const _shownTitles = 5;

  @override
  Widget build(BuildContext context) {
    final shows = preview.bundle.shows;
    final total =
        preview.freshCount +
        preview.receivedBeforeCount +
        preview.duplicateCount;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MyTvColors.indigo100),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          spacing: 8,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                color: MyTvColors.indigo100,
                shape: BoxShape.circle,
              ),
              child: SizedBox(
                width: 40,
                height: 40,
                child: Icon(
                  Icons.content_paste,
                  size: 20,
                  color: MyTvColors.indigo600,
                ),
              ),
            ),
            const Text(
              'Import Recommendations',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: MyTvColors.zinc900,
              ),
            ),
            Text.rich(
              TextSpan(
                text:
                    '${describeImportCounts(preview)} '
                    'recommendation${total == 1 ? '' : 's'}\nfrom ',
                children: [
                  TextSpan(
                    text: preview.from,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: MyTvColors.zinc500),
            ),
            if (shows.isNotEmpty)
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final show in shows.take(_shownTitles))
                    _TitleChip(label: show.title),
                  if (shows.length > _shownTitles)
                    _TitleChip(label: '+${shows.length - _shownTitles} more'),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _TitleChip extends StatelessWidget {
  const _TitleChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: MyTvColors.zinc100,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 100),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, color: MyTvColors.zinc900),
          ),
        ),
      ),
    );
  }
}

/// The small indigo text actions in the friends header.
class _HeaderTextButton extends StatelessWidget {
  const _HeaderTextButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: MyTvColors.indigo600,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      icon: Icon(icon, size: 12),
      label: Text(
        label,
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900),
      ),
    );
  }
}

/// The web's `flex-1 py-2 rounded-lg text-xs font-bold` form buttons, faded
/// when disabled.
class _FormButton extends StatelessWidget {
  const _FormButton({
    required this.label,
    required this.background,
    required this.foreground,
    required this.onPressed,
  });

  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null ? 0.5 : 1,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({
    required this.icon,
    required this.text,
    required this.color,
  });

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w900,
              letterSpacing: 1,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _InviteButton extends StatelessWidget {
  const _InviteButton({required this.copied, required this.onPressed});

  final bool copied;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null ? 0.5 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          boxShadow: myTvShadowSm,
        ),
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: MyTvColors.indigo200, width: 2),
          ),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      color: MyTvColors.indigo100,
                      borderRadius: BorderRadius.all(Radius.circular(8)),
                    ),
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: Icon(
                        Icons.copy,
                        size: 16,
                        color: MyTvColors.indigo600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GENERATE INVITE MSG',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1,
                            color: MyTvColors.indigo600,
                          ),
                        ),
                        Text(
                          'Copy ID & Secret',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: MyTvColors.zinc900,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (copied)
                    const Row(
                      children: [
                        Icon(Icons.check, size: 14, color: MyTvColors.green600),
                        SizedBox(width: 4),
                        Text(
                          'READY TO PASTE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: MyTvColors.green600,
                          ),
                        ),
                      ],
                    )
                  else
                    const Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: MyTvColors.zinc300,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A labelled read-only value with an indigo copy button.
class _CopyField extends StatelessWidget {
  const _CopyField({
    required this.label,
    required this.value,
    required this.copied,
    required this.onCopy,
    this.spaced = false,
  });

  final String label;
  final String value;
  final bool copied;
  final VoidCallback? onCopy;

  /// The web's `tracking-widest`, used for the secret.
  final bool spaced;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.45,
            color: MyTvColors.zinc400,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: MyTvColors.zinc200),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontFamily: 'monospace',
                      letterSpacing: spaced ? 1.2 : null,
                      color: MyTvColors.zinc900,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Opacity(
              opacity: onCopy == null ? 0.5 : 1,
              child: Tooltip(
                message: 'Copy',
                child: Material(
                  color: MyTvColors.indigo600,
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    onTap: onCopy,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(
                        copied ? Icons.check : Icons.copy,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel({required this.text, this.optional = false});

  final String text;
  final bool optional;

  static const _style = TextStyle(
    fontSize: 9,
    fontWeight: FontWeight.w900,
    color: MyTvColors.zinc500,
  );

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        text: text,
        style: _style,
        children: [
          if (optional)
            TextSpan(
              text: ' (OPTIONAL)',
              style: _style.copyWith(
                color: MyTvColors.zinc500.withValues(alpha: 0.6),
              ),
            ),
        ],
      ),
    );
  }
}

class _FormField extends StatelessWidget {
  const _FormField({
    required this.controller,
    required this.hint,
    this.autofocus = false,
    this.monospace = false,
    this.spaced = false,
  });

  final TextEditingController controller;
  final String hint;
  final bool autofocus;
  final bool monospace;
  final bool spaced;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      autofocus: autofocus,
      textCapitalization: spaced
          ? TextCapitalization.characters
          : TextCapitalization.none,
      style: TextStyle(
        fontSize: 16,
        fontFamily: monospace ? 'monospace' : null,
        letterSpacing: spaced ? 1.6 : null,
        color: MyTvColors.zinc900,
      ),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: const TextStyle(color: MyTvColors.zinc400),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.all(8),
        enabledBorder: _inputBorder(MyTvColors.zinc200),
        focusedBorder: _inputBorder(MyTvColors.indigo500, width: 2),
      ),
    );
  }
}

class _SuggestionChip extends StatelessWidget {
  const _SuggestionChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MyTvColors.zinc200,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, color: MyTvColors.zinc900),
          ),
        ),
      ),
    );
  }
}

class _EmptyFriends extends StatelessWidget {
  const _EmptyFriends();

  @override
  Widget build(BuildContext context) {
    return const CustomPaint(
      painter: _DashedBorderPainter(color: MyTvColors.zinc100, radius: 16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: MyTvColors.zinc50,
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Text(
            'No friends added yet.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              fontStyle: FontStyle.italic,
              color: MyTvColors.zinc400,
            ),
          ),
        ),
      ),
    );
  }
}

/// The web's `border-2 border-dashed`, which Flutter's borders cannot draw.
class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  static const _strokeWidth = 2.0;
  static const _dash = 6.0;
  static const _gap = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth;
    final rect = (Offset.zero & size).deflate(_strokeWidth / 2);
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    for (final PathMetric metric in path.computeMetrics()) {
      for (var start = 0.0; start < metric.length; start += _dash + _gap) {
        canvas.drawPath(metric.extractPath(start, start + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}

class _FriendRowFrame extends StatelessWidget {
  const _FriendRowFrame({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MyTvColors.zinc100),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(spacing: 8, children: children),
      ),
    );
  }
}

class _FriendRow extends StatelessWidget {
  const _FriendRow({
    super.key,
    required this.contact,
    required this.onRename,
    required this.onDelete,
  });

  final LocalContact contact;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return _FriendRowFrame(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                contact.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: MyTvColors.zinc900,
                ),
              ),
              Text(
                contact.friendProfileId ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: MyTvColors.zinc500,
                ),
              ),
            ],
          ),
        ),
        _RowIconButton(
          icon: Icons.edit_outlined,
          tooltip: 'Rename',
          color: MyTvColors.zinc300,
          onPressed: onRename,
        ),
        TapTwiceDeleteButton(
          tooltip: 'Delete friend',
          padding: 8,
          onDelete: onDelete,
        ),
      ],
    );
  }
}

class _RowIconButton extends StatelessWidget {
  const _RowIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(icon, size: 14, color: color),
        ),
      ),
    );
  }
}
