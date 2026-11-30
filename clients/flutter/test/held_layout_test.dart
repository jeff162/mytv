import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/shows/held_layout.dart';

void main() {
  for (final fixtureCase
      in (_loadFixture()['cases'] as List<dynamic>)
          .cast<Map<String, dynamic>>()) {
    test('held layout fixture: ${fixtureCase['id']}', () {
      final held = fixtureCase['held'];
      final live = _layout(fixtureCase['live']);
      final present = (fixtureCase['present'] as List<dynamic>)
          .cast<String>()
          .toSet();
      final result = holdLayout(
        held == null ? null : _layout(held),
        live,
        present,
      );
      expect(_json(result), fixtureCase['expected']);
      // Holding it again changes nothing, which HeldLayoutBuilder relies on.
      expect(_json(holdLayout(result, live, present)), fixtureCase['expected']);
    });
  }
}

List<LayoutSection> _layout(Object? json) => [
  for (final section in (json as List<dynamic>).cast<Map<String, dynamic>>())
    (
      key: section['key'] as String,
      ids: (section['ids'] as List<dynamic>).cast<String>(),
    ),
];

List<Map<String, Object>> _json(List<LayoutSection> layout) => [
  for (final section in layout) {'key': section.key, 'ids': section.ids},
];

Map<String, dynamic> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/held-layout.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/held-layout.json');
    }
    directory = parent;
  }
}
