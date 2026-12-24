// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Sources and friends (contacts) made in one client appear in the other
// after sync, with household sources off and on. How these tests work is in
// support.dart.

import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  final database = setUpCrossClient();
  final web = WebClient();

  /// Syncs [device], then checks both clients against [sources].
  Future<void> syncAndCheckSources(
    Device device,
    String profileId,
    ByName sources,
  ) async {
    await device.sync();
    expect(await device.sources(), sources, reason: 'Flutter sources');
    expect(await web.sources(profileId), sources, reason: 'web sources');
  }

  Future<void> syncAndCheckContacts(
    Device device,
    String profileId,
    ByName contacts,
  ) async {
    await device.sync();
    expect(await device.contacts(), contacts, reason: 'Flutter friends');
    expect(await web.contacts(profileId), contacts, reason: 'web friends');
  }

  group('cross-client sync', skip: skipWithoutServer, () {
    test(
      'web to Flutter: each source edit arrives, household sources off',
      () async {
        final profileId = await web.createProfile('Web sources');
        await web.setHouseholdSources(profileId, false);
        final device = await Device.joined(database(), profileId);
        final sources = <String, Map<String, Object?>>{};
        Future<void> syncAndCheck() =>
            syncAndCheckSources(device, profileId, sources);

        final netflix = await web.addSource(profileId, name: 'Netflix');
        final max = await web.addSource(profileId, name: 'Max');
        await web.addSource(profileId, name: 'Antenna', type: 'ota');
        sources['Netflix'] = expectedSource();
        sources['Max'] = expectedSource();
        sources['Antenna'] = expectedSource(type: 'ota');
        await syncAndCheck();

        await web.updateSource(profileId, max, {'name': 'HBO Max'});
        sources['HBO Max'] = sources.remove('Max')!;
        await syncAndCheck();

        await web.pauseSource(profileId, netflix);
        sources['Netflix'] = expectedSource(paused: true);
        await syncAndCheck();

        await web.resumeSource(profileId, netflix);
        sources['Netflix'] = expectedSource();
        await syncAndCheck();

        await web.addSource(
          profileId,
          name: 'Netflix Standard',
          aliasForSourceId: netflix,
        );
        await web.addSource(
          profileId,
          name: 'Cinemax',
          providedBySourceId: max,
        );
        sources['Netflix Standard'] = expectedSource(aliasFor: 'Netflix');
        sources['Cinemax'] = expectedSource(providedBy: 'HBO Max');
        await syncAndCheck();

        // Deleting a source unlinks what pointed at it.
        await web.deleteSource(profileId, netflix);
        sources.remove('Netflix');
        sources['Netflix Standard'] = expectedSource();
        await syncAndCheck();
      },
    );

    test(
      'Flutter to web: each source edit arrives, household sources off',
      () async {
        final profileId = await web.createProfile('Flutter sources');
        await web.setHouseholdSources(profileId, false);
        final device = await Device.joined(database(), profileId);
        final edits = device.sourceEdits;
        final sources = <String, Map<String, Object?>>{};
        Future<void> syncAndCheck() =>
            syncAndCheckSources(device, profileId, sources);
        Future<void> create(
          String name, {
          String type = 'streaming',
          String? aliasFor,
          String? providedBy,
        }) async => edits.createSource(
          name: name,
          type: type,
          networkName: null,
          aliasForSourceId: aliasFor == null
              ? null
              : (await device.source(aliasFor)).id,
          providedBySourceId: providedBy == null
              ? null
              : (await device.source(providedBy)).id,
          suspendedAt: null,
        );
        // Changes [name]'s fields given, keeping the rest, as the source
        // dialog and the Sources page's pause do.
        Future<void> update(String name, {String? rename, bool? paused}) async {
          final source = await device.source(name);
          await edits.updateSource(
            source,
            name: rename ?? source.name,
            type: source.type,
            networkName: source.networkName,
            aliasForSourceId: source.aliasForSourceId,
            providedBySourceId: source.providedBySourceId,
            suspendedAt: paused == null
                ? source.suspendedAt
                : paused
                ? DateTime.now().millisecondsSinceEpoch
                : null,
            isActive: paused == null ? source.isActive : !paused,
          );
        }

        await create('Netflix');
        await create('Max');
        await create('Antenna', type: 'ota');
        sources['Netflix'] = expectedSource();
        sources['Max'] = expectedSource();
        sources['Antenna'] = expectedSource(type: 'ota');
        await syncAndCheck();

        await update('Max', rename: 'HBO Max');
        sources['HBO Max'] = sources.remove('Max')!;
        await syncAndCheck();

        await update('Netflix', paused: true);
        sources['Netflix'] = expectedSource(paused: true);
        await syncAndCheck();

        await update('Netflix', paused: false);
        sources['Netflix'] = expectedSource();
        await syncAndCheck();

        await create('Netflix Standard', aliasFor: 'Netflix');
        await create('Cinemax', providedBy: 'HBO Max');
        sources['Netflix Standard'] = expectedSource(aliasFor: 'Netflix');
        sources['Cinemax'] = expectedSource(providedBy: 'HBO Max');
        await syncAndCheck();

        // Deleting a source unlinks what pointed at it.
        await edits.deleteSource(await device.source('Netflix'));
        sources.remove('Netflix');
        sources['Netflix Standard'] = expectedSource();
        await syncAndCheck();
      },
    );

    // Scenario 12 in docs/sync-scenarios.md.
    test('a profile keeps its own sources until it joins the household list, '
        'and can add the household sources to them on leaving', () async {
      final otherId = await web.createProfile('Household other');
      final profileId = await web.createProfile('Household device');
      await web.setHouseholdSources(otherId, false);
      await web.setHouseholdSources(profileId, false);
      await web.addSource(otherId, name: 'Netflix');
      await web.addSource(otherId, name: 'Max');
      // The household list starts from the other profile's.
      await web.setHouseholdSources(otherId, true);
      final household = <String, Map<String, Object?>>{
        'Netflix': expectedSource(),
        'Max': expectedSource(),
      };

      final device = await Device.joined(database(), profileId);
      final edits = device.sourceEdits;
      for (final (name, type) in [
        ('Netflix', 'streaming'),
        ('Antenna', 'ota'),
      ]) {
        await edits.createSource(
          name: name,
          type: type,
          networkName: null,
          aliasForSourceId: null,
          providedBySourceId: null,
          suspendedAt: null,
        );
      }
      await device.sync();
      final own = {
        'Netflix': expectedSource(),
        'Antenna': expectedSource(type: 'ota'),
      };
      expect(await device.sources(), own, reason: 'Flutter, own list');
      expect(await web.sources(profileId), own, reason: 'web, own list');
      expect(await web.sources(otherId), household, reason: 'household');

      // Joining switches to the household list and adds nothing to it.
      await device.setHouseholdSources(true);
      expect(await device.sources(), household, reason: 'Flutter sources');
      expect(await web.sources(profileId), household, reason: 'web sources');
      expect(await web.sources(otherId), household, reason: 'other profile');
      expect(
        (await device.source('Netflix')).id,
        await web.sourceId(otherId, 'Netflix'),
      );

      // Shared both ways with the other profile.
      await web.addSource(otherId, name: 'Hulu');
      household['Hulu'] = expectedSource();
      await device.sync();
      expect(await device.sources(), household, reason: 'Flutter sources');

      final max = await device.source('Max');
      await edits.updateSource(
        max,
        name: max.name,
        type: max.type,
        networkName: max.networkName,
        aliasForSourceId: max.aliasForSourceId,
        providedBySourceId: max.providedBySourceId,
        suspendedAt: DateTime.now().millisecondsSinceEpoch,
        isActive: false,
      );
      household['Max'] = expectedSource(paused: true);
      await device.sync();
      expect(await web.sources(otherId), household, reason: 'web sources');
      expect(await device.sources(), household, reason: 'Flutter sources');

      // Leaving brings back the profile's old list, and the household
      // list stays with the other profile.
      await device.setHouseholdSources(false);
      expect(await device.sources(), own, reason: 'Flutter, own list again');
      expect(await web.sources(profileId), own, reason: 'web, own list again');
      expect(await web.sources(otherId), household, reason: 'household kept');

      // Leaving with Add keeps the profile's own sources and adds the
      // household's, made on the device and sent.
      await device.setHouseholdSources(true);
      await device.setHouseholdSources(false, leave: 'copy');
      final merged = {...own, ...household};
      expect(await device.sources(), merged, reason: 'Flutter, merged');
      expect(await web.sources(profileId), merged, reason: 'web, merged');
      expect(await web.sources(otherId), household, reason: 'household kept');
    });

    test('a profile taken local goes on using the household list, and back '
        'on the server too', () async {
      await web.dropHouseholdList();
      final otherId = await web.createProfile('Household keeper');
      final profileId = await web.createProfile(
        'Household private',
        madeOnDevice: 'phone-household',
      );
      await web.addSource(otherId, name: 'Netflix');
      await web.addSource(profileId, name: 'Own');
      await web.setHouseholdSources(otherId, true);
      await web.setHouseholdSources(profileId, true);
      final device = await Device.joined(
        database(),
        profileId,
        deviceId: 'phone-household',
      );
      await device.sync();

      await device.takeLocal();
      await web.addSource(otherId, name: 'Max');
      await device.sourceEdits.createSource(
        name: 'Hulu',
        type: 'streaming',
        networkName: null,
        aliasForSourceId: null,
        providedBySourceId: null,
        suspendedAt: null,
      );
      await device.sync();
      final household = {
        for (final name in ['Netflix', 'Max', 'Hulu']) name: expectedSource(),
      };
      expect(await device.sources(), household, reason: 'Flutter sources');
      expect(await web.sources(otherId), household, reason: 'web sources');

      // It keeps the list while it is the only one using it.
      await web.setHouseholdSources(otherId, false);
      await device.sync();
      expect(await device.askedAboutHouseholdCopy(), isFalse);
      expect(await device.sources(), household);

      await device.syncWithServerAgain();
      expect(await web.sources(profileId), household);
      await web.setHouseholdSources(profileId, false);
      expect((await web.sources(profileId)).keys, ['Own']);
    });

    test('a profile deleted on the web and kept here goes on using the '
        'household list while another profile does', () async {
      await web.dropHouseholdList();
      final otherId = await web.createProfile('Household stays');
      final profileId = await web.createProfile('Household deleted');
      await web.addSource(otherId, name: 'Netflix');
      await web.setHouseholdSources(otherId, true);
      await web.setHouseholdSources(profileId, true);
      final device = await Device.joined(database(), profileId);
      await device.sync();

      await web.deleteProfile(profileId);
      await device.sync();
      await web.addSource(otherId, name: 'Max');
      await device.sync();

      expect((await web.profileIds()).private, contains(profileId));
      expect(await device.askedAboutHouseholdCopy(), isFalse);
      expect(
        (await device.sources()).keys,
        unorderedEquals(['Netflix', 'Max']),
      );
    });

    test('a profile deleted on the web that was the last to use the household '
        'list is asked about its sources', () async {
      await web.dropHouseholdList();
      final profileId = await web.createProfile('Household last');
      await web.addSource(profileId, name: 'Netflix');
      await web.setHouseholdSources(profileId, true);
      final device = await Device.joined(database(), profileId);
      await device.sync();
      await web.addSource(profileId, name: 'Max');
      await device.sync();

      await web.deleteProfile(profileId);
      await device.sync();
      // Registered from the next sync, which finds the list gone.
      await device.sync();

      expect(await device.askedAboutHouseholdCopy(), isTrue);
      expect(
        (await device.sources()).keys,
        unorderedEquals(['Netflix', 'Max']),
      );
      await device.setHouseholdSources(false, leave: 'copy');
      expect(await device.askedAboutHouseholdCopy(), isFalse);
      expect(
        (await device.sources()).keys,
        unorderedEquals(['Netflix', 'Max']),
      );
    });

    test('web to Flutter: each friend edit arrives on the next sync', () async {
      final friendId = await web.createProfile('Web friend');
      final profileId = await web.createProfile('Web friends');
      final device = await Device.joined(database(), profileId);
      final contacts = <String, Map<String, Object?>>{};
      Future<void> syncAndCheck() =>
          syncAndCheckContacts(device, profileId, contacts);

      final sid = await web.addContact(profileId, name: 'Sid');
      await web.addContact(profileId, name: 'Pat', friendProfileId: friendId);
      contacts['Sid'] = expectedContact();
      contacts['Pat'] = expectedContact(friendProfileId: friendId);
      await syncAndCheck();

      await web.renameContact(profileId, sid, 'Sidonie');
      contacts['Sidonie'] = contacts.remove('Sid')!;
      await syncAndCheck();

      await web.deleteContact(profileId, sid);
      contacts.remove('Sidonie');
      await syncAndCheck();
    });

    test('Flutter to web: each friend edit arrives on the next sync', () async {
      final friendId = await web.createProfile('Flutter friend');
      final profileId = await web.createProfile('Flutter friends');
      final device = await Device.joined(database(), profileId);
      final edits = device.contactEdits;
      final contacts = <String, Map<String, Object?>>{};
      Future<void> syncAndCheck() =>
          syncAndCheckContacts(device, profileId, contacts);

      await edits.createContact(name: 'Sid', friendProfileId: null);
      await edits.createContact(name: 'Pat', friendProfileId: friendId);
      contacts['Sid'] = expectedContact();
      contacts['Pat'] = expectedContact(friendProfileId: friendId);
      await syncAndCheck();

      await edits.updateContact(
        await device.contact('Sid'),
        name: 'Sidonie',
        friendProfileId: null,
      );
      contacts['Sidonie'] = contacts.remove('Sid')!;
      await syncAndCheck();

      await edits.updateContact(
        await device.contact('Pat'),
        name: 'Pat',
        friendProfileId: null,
      );
      contacts['Pat'] = expectedContact();
      await syncAndCheck();

      await edits.deleteContact(await device.contact('Sidonie'));
      contacts.remove('Sidonie');
      await syncAndCheck();
    });
  });
}
