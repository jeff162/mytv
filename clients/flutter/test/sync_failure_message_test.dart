// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/sync/sync_client.dart';
import 'package:mytv_flutter/src/sync/sync_failure_message.dart';

void main() {
  test('a failed sync is described without the raw error', () {
    expect(
      describeSyncFailure(
        SyncClientException('The server could not complete this request.', 500),
      ),
      'Sync failed because of a problem on the server. Your changes are kept '
      'on this device and will be sent on the next sync.',
    );
    expect(
      describeSyncFailure(SyncClientException('Profile not found', 404)),
      'Sync failed: Profile not found',
    );
    expect(
      describeSyncFailure(StateError('Bad state: database is locked')),
      'Sync failed on this device. Your changes are kept.',
    );
  });
}
