import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/config/dev_env.dart';

void main() {
  test('missing dev env file reads as empty', () async {
    final env = DevEnv(fileName: 'missing-test.env');

    expect(await env.read('MYTV_SERVER_BASE_URL'), isNull);
  });

  test('dev env reads simple quoted and exported values', () async {
    final file = File('test_dev.env');
    await file.writeAsString('''
# ignored
MYTV_SERVER_BASE_URL="http://mytv.local:3000"
export MYTV_USE_MDNS_DISCOVERY=1
''');
    addTearDown(() async {
      if (await file.exists()) await file.delete();
    });

    final env = DevEnv(fileName: file.path);

    expect(await env.read('MYTV_SERVER_BASE_URL'), 'http://mytv.local:3000');
    expect(await env.read('MYTV_USE_MDNS_DISCOVERY'), '1');
  });
}
