import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:mytv_flutter/src/sources/source_helper.dart';

void main() {
  final fixture = _loadFixture('service-suggestions.json');
  for (final fixtureCase
      in (fixture['cases'] as List<dynamic>).cast<Map<String, dynamic>>()) {
    test('service suggestions fixture: ${fixtureCase['id']}', () {
      final sources = _sources(fixtureCase);
      final expected = fixtureCase['expected'] as Map<String, dynamic>;

      final result = SourceHelper.suggestServices(
        fixtureCase['tmdbData'] as Map<String, Object?>?,
        sources,
      );

      expect(result.matches, expected['matches']);
      expect(result.hint, expected['hint']);
    });
  }

  final recommendationFixture = _loadFixture('recommendation-services.json');
  for (final fixtureCase
      in (recommendationFixture['cases'] as List<dynamic>)
          .cast<Map<String, dynamic>>()) {
    test('recommendation services fixture: ${fixtureCase['id']}', () {
      final recommendation =
          fixtureCase['recommendation'] as Map<String, dynamic>;
      final result = SourceHelper.recommendationServices(
        mediaType: readMediaType(recommendation['mediaType'])!,
        service: recommendation['service'] as String?,
        tmdbData: fixtureCase['tmdbData'] as Map<String, Object?>?,
        sources: _sources(fixtureCase),
      );

      expect(result, fixtureCase['expected']);
    });
  }

  final elsewhere = recommendationFixture['elsewhere'] as Map<String, dynamic>;
  for (final fixtureCase
      in (elsewhere['cases'] as List<dynamic>).cast<Map<String, dynamic>>()) {
    test('recommendation elsewhere fixture: ${fixtureCase['id']}', () {
      final result = SourceHelper.elsewhereAvailability(
        fixtureCase['tmdbData'] as Map<String, Object?>?,
      );
      final expected = fixtureCase['expected'] as Map<String, dynamic>?;
      if (expected == null) {
        expect(result, isNull);
        return;
      }
      expect(result?.kind.name, expected['kind']);
      expect(result?.names, expected['names'] ?? const <String>[]);
    });
  }
}

List<LocalSource> _sources(Map<String, dynamic> fixtureCase) =>
    (fixtureCase['sources'] as List<dynamic>)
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

Map<String, dynamic> _loadFixture(String name) {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/$name');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/$name');
    }
    directory = parent;
  }
}
