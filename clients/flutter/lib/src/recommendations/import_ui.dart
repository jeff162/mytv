// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Pieces shared by the two places a friend's code can be pasted: the Recs
// import panel and Friend Network's Import.

import 'package:material_ui/material_ui.dart';

import '../contacts/friend_network_sheet.dart';
import '../theme/mytv_theme.dart';

/// What a backup pasted into an import box is told. Flutter cannot restore
/// backups yet, so it points at the web app.
const backupImportMessage =
    'This is a backup file. Restore it from Settings > Manage Data.';

/// The server's wording for the same refusals (`POST /api/share/import`).
const unreadableShareCodeMessage =
    "This share code holds a title this version of MyTV can't read. "
    'Update MyTV and try again.';

const damagedShareCodeMessage =
    "This share code was changed on the way, so it can't be imported. Ask "
    'the sender to copy the whole message and send it again.';

const ownShareCodeMessage =
    "This share code is from you, so there's nothing to import.";

String unknownSenderPrompt(String name) =>
    "This recommendation is from $name, who isn't in your Friend Network "
    'yet. Add them? After adding them, you can click Import again.';

/// The web's `offerToAddSender` (`src/lib/unknownSender.ts`). A share code
/// names its sender, so an import of one from someone who isn't a friend yet
/// offers to add them from the code itself. Null when the user says no.
Future<FriendDraft?> offerToAddSender(
  BuildContext context, {
  required String name,
  required String profileId,
}) async {
  final yes = await _confirm(context, unknownSenderPrompt(name));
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
