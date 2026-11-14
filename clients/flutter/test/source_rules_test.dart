import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/sources/source_helper.dart';

void main() {
  final fixture = _loadFixture();
  for (final fixtureCase
      in (fixture['cases'] as List<dynamic>).cast<Map<String, dynamic>>()) {
    final sources = (fixtureCase['sources'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map(
          (source) => LocalSource(
            id: source['id'] as String,
            profileId: 'profile-1',
            name: source['name'] as String,
            type: (source['type'] as String?) ?? 'streaming',
            isActive: source['isActive'] != false,
            updatedAt: 1577836800000,
            networkName: source['networkName'] as String?,
            aliasForSourceId: source['aliasForSourceId'] as String?,
            providedBySourceId: source['providedBySourceId'] as String?,
            suspendedAt: source['suspendedAt'] as int?,
          ),
        )
        .toList();
    final expected = fixtureCase['expected'] as Map<String, dynamic>;

    test('source rules fixture: ${fixtureCase['id']} (sources)', () {
      // Every source in the case needs an expectation, so a new source
      // cannot slip in untested.
      final actual = <String, Map<String, Object?>>{
        for (final source in sources)
          source.id: {
            'root': SourceHelper.aliasRootSource(source, sources).id,
            'active': SourceHelper.effectiveActive(source, sources),
            'label': SourceHelper.relationshipLabel(source, sources),
            'dependsOn': [
              for (final target in sources)
                if (SourceHelper.dependsOnSource(source, target.id, sources))
                  target.id,
            ]..sort(),
          },
      };
      expect(actual, expected['sources']);
    });

    test('source rules fixture: ${fixtureCase['id']} (services)', () {
      for (final expectedService
          in (expected['services'] as List<dynamic>)
              .cast<Map<String, dynamic>>()) {
        final service = expectedService['service'] as String?;
        final show = LocalShow(
          id: 'show-1',
          profileId: 'profile-1',
          title: 'Show',
          status: 'watching',
          updatedAt: 1577836800000,
          service: service,
        );
        expect({
          'service': service,
          'display': SourceHelper.displaySourceName(service, sources),
          'suspended': SourceHelper.isShowSuspended(show, sources),
          'suspendedSince': SourceHelper.suspendedAtForShow(show, sources),
        }, expectedService);
      }
    });
  }
}

Map<String, dynamic> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/source-rules.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/source-rules.json');
    }
    directory = parent;
  }
}
