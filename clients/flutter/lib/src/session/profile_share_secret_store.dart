// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:math';

import '../local/local_database.dart';

/// Each profile's share secret, the key for the share codes it sends to
/// friends. A server profile's secret comes from the server
/// (`SyncOrchestrator` fetches it); a profile created on this device
/// gets a new one. It is short and kept in ordinary settings on
/// purpose: docs/architecture.md, "Share secrets", explains why.
class ProfileShareSecretStore {
  const ProfileShareSecretStore(this.database);

  final LocalDatabase database;

  static const String _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  static const int _length = 8;

  static String newSecret() {
    final random = Random.secure();
    return List.generate(
      _length,
      (_) => _alphabet[random.nextInt(_alphabet.length)],
    ).join();
  }

  Future<String?> read(String profileId) async {
    final value = await database.getSetting(_key(profileId));
    return value == null || value.isEmpty ? null : value;
  }

  Future<void> save(String profileId, String secret) {
    return database.setSetting(key: _key(profileId), value: secret);
  }

  String _key(String profileId) => 'profile.shareSecret.$profileId';
}
