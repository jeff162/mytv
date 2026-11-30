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

const secretMismatchMessage =
    'Unauthorized recommendation: Unable to decrypt bundle. Secret mismatch.';

/// The server's wording for the same refusal (`POST /api/share/import`).
const unreadableShareCodeMessage =
    "This share code holds a title this version of MyTV can't read. "
    'Update MyTV and try again.';

/// What an import does next when it can't open a share code because the
/// sender isn't a friend yet, or is one saved without their shared secret.
sealed class UnreadableCodeStep {
  const UnreadableCodeStep();
}

/// Open Add Friend filled in with [draft].
class AddFriendStep extends UnreadableCodeStep {
  const AddFriendStep(this.draft);

  final FriendDraft draft;
}

/// Show [message] in the import box.
class UnreadableCodeError extends UnreadableCodeStep {
  const UnreadableCodeError(this.message);

  final String message;
}

/// The user said no.
class UnreadableCodeCancelled extends UnreadableCodeStep {
  const UnreadableCodeCancelled();
}

/// Shown when Add Friend has a profile ID but no secret, as on the web
/// (`FRIEND_SECRET_REQUIRED`).
const friendSecretRequiredMessage =
    "Add their shared secret too. Without it, MyTV can't open the "
    'recommendations they send you.';

String unknownFriendPrompt(String name) =>
    "This recommendation is from $name, who isn't in your Friend Network "
    'yet. Adding them takes their profile ID and shared secret, which they '
    'can copy from their Friend Network as a friend invite. Add them now? '
    'After adding them, you can click Import again.';

String householdFriendPrompt(String name, {required bool alreadyFriend}) =>
    alreadyFriend
    ? 'You added $name without their shared secret. $name is a profile in '
          'this household: fill it in for you? After saving, you can click '
          'Import again.'
    : 'This recommendation is from $name, a profile in this household who '
          "isn't in your Friend Network yet. Add them? "
          'Afterwards, restart the Import.';

String missingSecretMessage(String name) =>
    "You added $name without their shared secret, so this code can't be "
    "opened. Paste $name's friend invite here to finish adding them.";

/// The web's `unreadableCodeStep` (`src/lib/friendSecret.ts`). A share code
/// is encrypted with the sender's secret, so the friend needs it before
/// anything they send can be read. When the sender is another profile in
/// this household, [loadHouseholdSecret] gets their secret from the server
/// and the user is offered it; it is never filled in without asking.
/// [alreadyFriend] is true for a friend saved without a secret.
Future<UnreadableCodeStep> unreadableCodeStep(
  BuildContext context, {
  required String name,
  required String profileId,
  required bool alreadyFriend,
  required Future<String?> Function(String profileId) loadHouseholdSecret,
}) async {
  String? householdSecret;
  try {
    householdSecret = await loadHouseholdSecret(profileId);
  } catch (_) {
    // No server, or it can't be reached: there is nothing to offer.
  }
  if (!context.mounted) return const UnreadableCodeCancelled();
  if (householdSecret != null && householdSecret.isNotEmpty) {
    final yes = await _confirm(
      context,
      householdFriendPrompt(name, alreadyFriend: alreadyFriend),
    );
    return yes
        ? AddFriendStep(
            FriendDraft(
              name: name,
              friendProfileId: profileId,
              secret: householdSecret,
            ),
          )
        : const UnreadableCodeCancelled();
  }
  if (alreadyFriend) return UnreadableCodeError(missingSecretMessage(name));
  final yes = await _confirm(context, unknownFriendPrompt(name));
  return yes
      ? AddFriendStep(
          FriendDraft(name: name, friendProfileId: profileId, secret: null),
        )
      : const UnreadableCodeCancelled();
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
