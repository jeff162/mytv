import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/generated/shared_messages.dart';

// shared_messages.dart is generated from shared/messages.json, which the server
// and web app read directly. This fails when the JSON changed and
// `npm run gen:shared-messages` wasn't run, or the Dart file was edited by
// hand.
void main() {
  test('the generated messages match shared/messages.json', () {
    expect(SharedMessages.templates, _loadMessages());
  });

  test('a message fills its placeholders', () {
    expect(
      SharedMessages.shareUnknownSender('Dana'),
      SharedMessages.shareUnknownSenderTemplate.replaceAll('{name}', 'Dana'),
    );
    expect(SharedMessages.shareUnknownSender('Dana'), isNot(contains('{')));
    expect(SharedMessages.backupRatingInvalid(5), contains('0 to 5.'));
  });
}

Map<String, dynamic> _loadMessages() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/shared/messages.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find shared/messages.json');
    }
    directory = parent;
  }
}
