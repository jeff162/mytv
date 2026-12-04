// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Pieces shared by the two places a friend's code can be pasted: the Recs
// import panel and Friend Network's Import.

import 'package:material_ui/material_ui.dart';

import '../contacts/friend_network_sheet.dart';
import '../generated/shared_messages.dart';
import '../theme/mytv_theme.dart';
import 'share_bundle.dart';

/// What a backup pasted into an import box is told. Flutter cannot restore
/// backups yet, so it points at the web app.
const backupImportMessage =
    'This is a backup file. Restore it from Settings > Manage Data.';

/// The refusal for a share code of another version, in the server's words
/// (shared/messages.json).
String otherVersionMessage(OtherVersionBundle bundle) =>
    bundle.newer ? SharedMessages.shareNewer : SharedMessages.shareOlder;

/// The web's `offerToAddSender` (`src/lib/unknownSender.ts`). A share code
/// names its sender, so an import of one from someone who isn't a friend yet
/// offers to add them from the code itself. Null when the user says no.
Future<FriendDraft?> offerToAddSender(
  BuildContext context, {
  required String name,
  required String profileId,
}) async {
  final yes = await _confirm(context, SharedMessages.shareUnknownSender(name));
  return yes ? FriendDraft(name: name, friendProfileId: profileId) : null;
}

/// The web asks with the browser's confirm box.
Future<bool> _confirm(BuildContext context, String message) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      content: Text(message),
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

/// The paste box's look on the web: white, a light indigo border, rounded.
InputDecoration importTextBoxDecoration(BuildContext context, String hint) {
  return myTvInputDecoration(
    context,
    hint: hint,
    borderColor: MyTvPalette.of(context).accentBorder,
    isDense: false,
  );
}
