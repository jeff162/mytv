// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Pieces shared by the two places a friend's code can be pasted: the Recs
// import panel and Friend Network's Import.

import 'package:material_ui/material_ui.dart';

import '../theme/mytv_theme.dart';
import 'share_import_service.dart';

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

/// Asks whether to add the unknown sender of a share code as a friend, with
/// the web's wording.
Future<bool> confirmAddUnknownSender(
  BuildContext context,
  UnknownSender sender,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      content: Text(
        'This recommendation is from an unrecognized friend (${sender.name}). '
        'Would you like to add them to your Friend Network now? After adding '
        'them, you can click Import again.',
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

/// The paste box's look on the web: white, a light indigo border, rounded.
InputDecoration importTextBoxDecoration(BuildContext context, String hint) {
  return myTvInputDecoration(
    context,
    hint: hint,
    borderColor: MyTvPalette.of(context).accentBorder,
    isDense: false,
  );
}
