import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/sources/source_helper.dart';

void main() {
  final fixture = _loadFixture();
  for (final fixtureCase
      in (fixture['cases'] as List<dynamic>).cast<Map<String, dynamic>>()) {
    test('service suggestions fixture: ${fixtureCase['id']}', () {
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

      final result = SourceHelper.suggestServices(
        fixtureCase['tmdbData'] as Map<String, Object?>?,
        sources,
      );

      expect(result.matches, expected['matches']);
      expect(result.hint, expected['hint']);
    });
  }
}

Map<String, dynamic> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File(
      '${directory.path}/test/fixtures/service-suggestions.json',
    );
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/service-suggestions.json');
    }
    directory = parent;
  }
}
