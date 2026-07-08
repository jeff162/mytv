// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

Future<bool> confirmClearTmdbApiKeyDialog({
  required BuildContext context,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Remove TMDB API Key'),
        content: const Text(
          'Remove the stored TMDB API key from this device? TMDB search and refresh will stop until you add a new key.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      );
    },
  );

  return confirmed == true;
}

Future<bool> confirmResetDeviceDataDialog({
  required BuildContext context,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Reset Device Data'),
        content: const Text(
          'This clears local shows, sources, recommendations, contacts, queued sync operations, profiles, auth/session state, and TMDB key from this device. Continue?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Reset Device'),
          ),
        ],
      );
    },
  );

  return confirmed == true;
}
