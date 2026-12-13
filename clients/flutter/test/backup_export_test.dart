import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/backup/backup_export.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/session/session_models.dart';

void main() {
  final fixture = _loadFixture();
  final device = fixture['device'] as Map<String, dynamic>;
  final expected = fixture['expected'] as Map<String, dynamic>;

  DeviceBackupInput input() {
    final session = device['session'] as Map<String, dynamic>;
    final settings = session['accountSettings'] as Map<String, dynamic>;
    final profile = device['profile'] as Map<String, dynamic>;
    return DeviceBackupInput(
      session: SessionBootstrapResult(
        accountId: session['accountId'] as String,
        instanceId: session['instanceId'] as String,
        serverName: session['serverName'] as String,
        mdnsName: session['mdnsName'] as String?,
        canProvideTmdbKey: false,
        profiles: const [],
        activeProfileId: profile['id'] as String,
        accountSettings: AccountSettingsSnapshot(
          showRecommendations: settings['showRecommendations'] as bool,
        ),
      ),
      profile: AppProfile(
        id: profile['id'] as String,
        name: profile['name'] as String,
        initials: profile['initials'] as String?,
        color: profile['color'] as String?,
        originKind: profile['originKind'] as String,
        useHouseholdSources: profile['useHouseholdSources'] as bool,
        householdJoinedAt: profile['householdJoinedAt'] as int?,
        searchForMatches: profile['searchForMatches'] as bool,
      ),
      schemaVersion: device['schemaVersion'] as int,
      exportedAt: fixture['exportedAt'] as int,
      shows: [
        for (final show in (device['shows'] as List).cast<Map>())
          LocalShow(
            id: show['id'] as String,
            profileId: show['profileId'] as String,
            title: show['title'] as String,
            status: show['status'] as String,
            updatedAt: show['updatedAt'] as int,
            service: show['service'] as String?,
            isArchived: show['isArchived'] as bool,
            rawJson: jsonEncode(show['rawJson']),
          ),
      ],
      sources: [
        for (final source in (device['sources'] as List).cast<Map>())
          LocalSource(
            id: source['id'] as String,
            profileId: source['profileId'] as String,
            name: source['name'] as String,
            type: source['type'] as String,
            isActive: source['isActive'] as bool,
            updatedAt: source['updatedAt'] as int,
            networkName: source['networkName'] as String?,
            aliasForSourceId: source['aliasForSourceId'] as String?,
            providedBySourceId: source['providedBySourceId'] as String?,
            suspendedAt: source['suspendedAt'] as int?,
            detailsVersion: source['detailsVersion'] as int,
            availabilityVersion: source['availabilityVersion'] as int,
            relationshipVersion: source['relationshipVersion'] as int,
          ),
      ],
      recommendations: [
        for (final rec in (device['recommendations'] as List).cast<Map>())
          LocalRecommendation(
            id: rec['id'] as String,
            profileId: rec['profileId'] as String,
            title: rec['title'] as String,
            updatedAt: rec['updatedAt'] as int,
            notes: rec['notes'] as String?,
            service: rec['service'] as String?,
            rawJson: jsonEncode(rec['rawJson']),
          ),
      ],
      contacts: [
        for (final contact in (device['contacts'] as List).cast<Map>())
          LocalContact(
            id: contact['id'] as String,
            profileId: contact['profileId'] as String,
            name: contact['name'] as String,
            updatedAt: contact['updatedAt'] as int,
            friendProfileId: contact['friendProfileId'] as String?,
          ),
      ],
      recommenders: [
        for (final row in (device['recommenders'] as List).cast<Map>())
          LocalRecommender.fromRow(row.cast<String, Object?>()),
      ],
      episodeMarks: [
        for (final row in (device['episodeMarks'] as List).cast<Map>())
          LocalEpisodeMark.read(
            row.cast<String, Object?>(),
            profileId: row['profileId'] as String,
          )!,
      ],
    );
  }

  test('a profile backup matches the server format', () async {
    final backup = await buildDeviceBackup(DeviceBackupKind.profile, input());
    expect(backup, expected['profile']);
  });

  test('a shows-only backup matches the server format', () async {
    final backup = await buildDeviceBackup(DeviceBackupKind.showsOnly, input());
    expect(backup, expected['showsOnly']);
  });

  test('the integrity hash matches the server on awkward values', () async {
    for (final vector in (fixture['hashVectors'] as List).cast<Map>()) {
      expect(
        await backupIntegrityHash(
          (vector['value'] as Map).cast<String, Object?>(),
        ),
        vector['hash'],
        reason: jsonEncode(vector['value']),
      );
    }
  });

  test('whole-number doubles are written as JavaScript writes them', () {
    // The fixture file is written by JavaScript, so its numbers never
    // reach Dart as doubles like 4.0; device rows can.
    expect(
      canonicalJson({'a': 4.0, 'b': -0.0}),
      canonicalJson({'a': 4, 'b': 0}),
    );
    expect(canonicalJson({'a': 4.5}), '{"a":4.5}');
  });

  test('a profile using the household list carries its own list too', () async {
    final base = input();
    DeviceBackupInput sharing(List<LocalSource> own) => DeviceBackupInput(
      session: base.session,
      profile: base.profile.copyWith(
        useHouseholdSources: true,
        householdJoinedAt: () => 1700000000000,
      ),
      shows: base.shows,
      sources: base.sources,
      ownSources: own,
      recommendations: base.recommendations,
      contacts: base.contacts,
      recommenders: base.recommenders,
      schemaVersion: base.schemaVersion,
      exportedAt: base.exportedAt,
    );
    final own = [
      const LocalSource(
        id: 'own-1',
        profileId: 'profile-1',
        name: 'Old',
        type: 'streaming',
        isActive: true,
        updatedAt: 1000,
      ),
    ];

    final backup = await buildDeviceBackup(
      DeviceBackupKind.profile,
      sharing(own),
    );
    expect((backup['profile'] as Map)['useHouseholdSources'], 1);
    expect((backup['profile'] as Map)['householdJoinedAt'], 1700000000000);
    expect(backup['sources'], expected['profile']['sources']);
    expect(
      [
        for (final row in (backup['ownSources'] as List).cast<Map>())
          row['name'],
      ],
      ['Old'],
    );

    final showsOnly = await buildDeviceBackup(
      DeviceBackupKind.showsOnly,
      sharing(own),
    );
    expect(showsOnly.containsKey('ownSources'), isFalse);
  });

  test('a profile only on this device carries no server identity', () async {
    final base = input();
    final backup = await buildDeviceBackup(
      DeviceBackupKind.profile,
      DeviceBackupInput(
        session: SessionBootstrapResult(
          accountId: 'local',
          instanceId: '',
          mdnsName: null,
          canProvideTmdbKey: false,
          profiles: const [],
          activeProfileId: base.profile.id,
        ),
        profile: base.profile,
        shows: base.shows,
        sources: base.sources,
        recommendations: base.recommendations,
        contacts: base.contacts,
        recommenders: base.recommenders,
        schemaVersion: base.schemaVersion,
        exportedAt: base.exportedAt,
      ),
    );
    expect(backup['instanceId'], isNull);
    expect(backup['serverName'], isNull);
  });
}

Map<String, dynamic> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/backup-export.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/backup-export.json');
    }
    directory = parent;
  }
}
