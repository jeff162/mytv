import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/generated/certificate_panel_text.dart';
import 'package:mytv_flutter/src/generated/protocol.dart';
import 'package:mytv_flutter/src/generated/shared_messages.dart';

// shared_messages.dart and certificate_panel_text.dart are generated from
// shared/messages.json and shared/certificate-panel.json (and protocol.dart
// from shared/protocol.json), which the server and
// web app read directly. This fails when the JSON changed and
// `npm run gen:shared-messages` wasn't run, or a Dart file was edited by hand.
void main() {
  test('the generated messages match shared/messages.json', () {
    expect(SharedMessages.templates, _loadJson('messages.json'));
  });

  test('the certificate panel text matches shared/certificate-panel.json', () {
    expect(CertificatePanelText.toJson(), _loadJson('certificate-panel.json'));
  });

  test('the protocol matches shared/protocol.json', () {
    expect(ApiProtocol.toJson(), _loadJson('protocol.json'));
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

Map<String, dynamic> _loadJson(String name) {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/shared/$name');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find shared/$name');
    }
    directory = parent;
  }
}
