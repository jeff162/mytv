// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/session/profile_avatar.dart';

// The web's src/lib/profileAvatar.ts is held to the same fixture.
void main() {
  final fixture = _loadFixture();

  test('the palette and default color match the shared fixture', () {
    expect(
      profileColors.map((color) => color.hex).toList(),
      fixture['palette'],
    );
    expect(defaultProfileColor, fixture['defaultColor']);
  });

  test('initials from a name follow the shared fixture', () {
    for (final entry in (fixture['initialsFromName'] as List).cast<Map>()) {
      expect(
        initialsFromName(entry['name'] as String),
        entry['initials'],
        reason: entry['name'] as String,
      );
    }
  });

  test(
    'typed initials and colors are stored or refused as the fixture says',
    () {
      for (final entry in (fixture['normalizeInitials'] as List).cast<Map>()) {
        final input = entry['input'] as String;
        final refused = entry['refused'] == true;
        expect(profileInitialsFit(input), !refused, reason: input);
        if (!refused) {
          expect(
            normalizeProfileInitials(input),
            entry['stored'],
            reason: input,
          );
        }
      }
      for (final entry in (fixture['normalizeColor'] as List).cast<Map>()) {
        final input = entry['input'] as String;
        expect(
          normalizeProfileColor(input),
          entry['refused'] == true ? null : entry['stored'],
          reason: input,
        );
      }
    },
  );
}

// Walks up from the working directory, as the other shared-fixture tests
// do, so the test runs from the package or the repository root.
Map<String, Object?> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/profile-avatar.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/profile-avatar.json');
    }
    directory = parent;
  }
}
