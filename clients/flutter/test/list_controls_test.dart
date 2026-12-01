import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/list_controls.dart';

void main() {
  final fixture = _loadFixture();
  List<Map<String, dynamic>> rows(String key) =>
      (fixture[key] as List<dynamic>).cast<Map<String, dynamic>>();
  final shows = [
    for (final row in rows('shows'))
      LocalShow(
        id: row['id'] as String,
        profileId: 'profile-1',
        title: row['title'] as String,
        status: 'watching',
        service: row['service'] as String?,
        isArchived: row['isArchived'] == 1,
        updatedAt: 0,
        rawJson: jsonEncode(row),
      ),
  ];
  final sources = [
    for (final row in rows('sources'))
      LocalSource(
        id: row['id'] as String,
        profileId: 'profile-1',
        name: row['name'] as String,
        type: 'streaming',
        isActive: true,
        providedBySourceId: row['providedBySourceId'] as String?,
        updatedAt: 0,
      ),
  ];

  (fixture['sorted'] as Map<String, dynamic>).forEach((sort, expected) {
    test('list controls fixture: sort by $sort', () {
      final sorted = sortTitles(shows, ListSort.values.byName(sort), sources);
      expect([for (final show in sorted) show.id], expected);
    });
  });

  test('list controls fixture: search', () {
    for (final row in rows('search')) {
      final search = row['search'] as String;
      expect(
        [
          for (final show in shows)
            if (matchesSearch(show.title, search)) show.id,
        ],
        row['expected'],
        reason: search,
      );
    }
  });

  test('list controls fixture: letters', () {
    for (final row in rows('letters')) {
      expect(titleLetter(row['title'] as String), row['letter']);
    }
  });

  test('list controls fixture: stored sorts', () {
    for (final row in rows('stored')) {
      final list = SortList.values.byName(row['list'] as String);
      expect(list.parse(row['stored'] as String?).name, row['expected']);
    }
  });
}

Map<String, dynamic> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/list-controls.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/list-controls.json');
    }
    directory = parent;
  }
}
