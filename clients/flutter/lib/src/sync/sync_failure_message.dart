// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'sync_client.dart';

/// What to tell the user about a sync that failed for a reason other than
/// being offline. The error itself goes to the debug log, not the screen.
String describeSyncFailure(Object error) {
  if (error is SyncClientException) {
    // The server writes its refusals for people.
    if (error.statusCode >= 400 && error.statusCode < 500) {
      return 'Sync failed: ${error.message}';
    }
    return 'Sync failed because of a problem on the server. Your changes '
        'are kept on this device and will be sent on the next sync.';
  }
  return 'Sync failed on this device. Your changes are kept.';
}
