// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Pieces shared by the two places a friend's code can be pasted: the Recs
// import panel and Friend Network's Import.

import 'package:flutter/material.dart';

import '../theme/mytv_theme.dart';
import 'share_import_service.dart';

/// What a backup pasted into an import box is told. Flutter cannot restore
/// backups yet, so it points at the web app.
const backupImportMessage =
    'This is a backup file. Restore it from Settings > Manage Data in the web '
    'app.';

const secretMismatchMessage =
    'Unauthorized recommendation: Unable to decrypt bundle. Secret mismatch.';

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
InputDecoration importTextBoxDecoration(String hint) {
  OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: color, width: width),
  );
  return InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: MyTvColors.zinc400),
    filled: true,
    fillColor: Colors.white,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    enabledBorder: border(MyTvColors.indigo100, 1),
    focusedBorder: border(MyTvColors.indigo500, 2),
  );
}
