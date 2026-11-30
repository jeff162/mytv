// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../contacts/friend_network_sheet.dart';
import '../theme/message_box.dart';
import '../theme/mytv_theme.dart';
import 'import_ui.dart';
import 'share_bundle.dart';
import 'share_import_service.dart';

/// The web `RecList` import panel, which opens in the page under the header:
/// paste a friend's code from the clipboard or by hand. A recommendation
/// code is checked, confirmed and imported; a friend invite opens Friend
/// Network to add the friend.
class ImportRecommendationPanel extends StatefulWidget {
  const ImportRecommendationPanel({
    super.key,
    required this.checkShareCode,
    required this.importShareCode,
    this.loadHouseholdSecret,
    required this.onAddFriend,
    required this.onClose,
  });

  final Future<ShareImportCheck> Function(ShareEnvelope envelope)
  checkShareCode;

  /// Returns how many recommendations were added.
  final Future<int> Function(ShareImportPreview preview) importShareCode;

  /// Another household profile's share secret, offered when that profile
  /// sends a code this one can't open yet. Null without a server.
  final Future<String?> Function(String profileId)? loadHouseholdSecret;

  /// Opens Friend Network's Add Friend form filled in from an invite, or
  /// with an unknown sender's name and profile id.
  final ValueChanged<FriendDraft> onAddFriend;
  final VoidCallback onClose;

  @override
  State<ImportRecommendationPanel> createState() =>
      _ImportRecommendationPanelState();
}

class _ImportRecommendationPanelState extends State<ImportRecommendationPanel> {
  /// The web shows the success message this long, then closes the panel.
  static const _successDelay = Duration(seconds: 2);

  final _payloadController = TextEditingController();
  bool _showManualPaste = false;
  bool _busy = false;
  String? _error;
  String? _success;
  Timer? _closeTimer;

  @override
  void dispose() {
    _closeTimer?.cancel();
    _payloadController.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    setState(() => _error = null);
    final String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      setState(() {
        _error = "Couldn't read the clipboard. Use the manual paste box below.";
        _showManualPaste = true;
      });
      return;
    }
    if (text == null || text.trim().isEmpty) {
      setState(
        () => _error =
            'Clipboard is empty. Copy a recommendation message and try again.',
      );
      return;
    }
    _payloadController.text = text;
    await _runImport(text);
  }

  Future<void> _runImport(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || _busy) return;
    setState(() {
      _error = null;
      _success = null;
    });

    switch (readImportedBundle(text)) {
      case UnreadableBundle():
        setState(() => _error = 'Invalid format. Paste a valid MyTV bundle.');
      case BackupBundle():
        setState(() => _error = backupImportMessage);
      case FriendInviteBundle(:final name, :final profileId, :final secret):
        _payloadController.clear();
        widget.onAddFriend(
          FriendDraft(name: name, friendProfileId: profileId, secret: secret),
        );
        widget.onClose();
      case ShareCodeBundle(:final envelope):
        await _importShareCode(envelope);
    }
  }

  Future<void> _importShareCode(ShareEnvelope envelope) async {
    setState(() => _busy = true);
    try {
      final check = await widget.checkShareCode(envelope);
      if (!mounted) return;
      switch (check) {
        case UnknownSender(:final name, :final profileId):
          await _askForSecret(name, profileId, alreadyFriend: false);
        case MissingSecret(:final contact):
          await _askForSecret(
            contact.name,
            contact.friendProfileId ?? envelope.senderId,
            alreadyFriend: true,
          );
        case SecretMismatch():
          setState(() => _error = secretMismatchMessage);
        case UnreadableShareCode():
          setState(() => _error = unreadableShareCodeMessage);
        case ShareImportPreview():
          if (!await _confirmImport(check)) return;
          final count = await widget.importShareCode(check);
          if (!mounted) return;
          _payloadController.clear();
          setState(
            () => _success =
                'Imported $count recommendation${count == 1 ? '' : 's'} from '
                '${check.from}!',
          );
          _closeTimer = Timer(_successDelay, widget.onClose);
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Import failed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Opens Add Friend for a sender whose secret this profile lacks, or says
  /// what to do (`unreadableCodeStep`).
  Future<void> _askForSecret(
    String name,
    String profileId, {
    required bool alreadyFriend,
  }) async {
    final step = await unreadableCodeStep(
      context,
      name: name,
      profileId: profileId,
      alreadyFriend: alreadyFriend,
      loadHouseholdSecret: widget.loadHouseholdSecret ?? (_) async => null,
    );
    if (!mounted) return;
    switch (step) {
      case AddFriendStep(:final draft):
        widget.onAddFriend(draft);
      case UnreadableCodeError(:final message):
        setState(() => _error = message);
      case UnreadableCodeCancelled():
        break;
    }
  }

  /// The web asks with the browser's confirm box.
  Future<bool> _confirmImport(ShareImportPreview preview) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(
          '${describeImportCounts(preview)} recommendations from '
          '${preview.from}.\n\nImport now?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.accentTint,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.accentBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            if (_error != null) MessageBox(message: _error!, isError: true),
            if (_success != null)
              MessageBox(message: _success!, isError: false),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'IMPORT RECOMMENDATION',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1,
                      color: palette.onAccentTint,
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: widget.onClose,
                  child: Text(
                    'CANCEL',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: palette.textTertiary,
                    ),
                  ),
                ),
              ],
            ),
            _WideButton(
              icon: Icons.content_paste,
              label: 'PASTE FROM CLIPBOARD',
              onPressed: _busy ? null : () => unawaited(_pasteFromClipboard()),
            ),
            if (_showManualPaste) ...[
              SizedBox(
                height: 96,
                child: TextField(
                  controller: _payloadController,
                  expands: true,
                  maxLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  style: TextStyle(
                    fontSize: 16,
                    fontFamily: 'monospace',
                    color: MyTvPalette.of(context).text,
                  ),
                  decoration: importTextBoxDecoration(
                    context,
                    'Paste the code your friend sent you here...',
                  ),
                ),
              ),
              _WideButton(
                label: 'IMPORT NOW',
                onPressed: _busy
                    ? null
                    : () => unawaited(_runImport(_payloadController.text)),
              ),
            ] else
              TextButton(
                onPressed: () => setState(() => _showManualPaste = true),
                style: TextButton.styleFrom(
                  foregroundColor: palette.focus,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'OR PASTE MANUALLY',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The web's full-width indigo panel button (`py-3 font-black uppercase`).
class _WideButton extends StatelessWidget {
  const _WideButton({required this.label, required this.onPressed, this.icon});

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1A000000),
            offset: Offset(0, 4),
            blurRadius: 6,
            spreadRadius: -1,
          ),
        ],
      ),
      child: Material(
        color: palette.accent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: palette.onAccent),
                  const SizedBox(width: 8),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                    color: palette.onAccent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
