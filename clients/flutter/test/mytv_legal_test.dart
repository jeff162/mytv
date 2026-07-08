import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/legal/mytv_legal.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('MyTV license registry entry includes full PolyForm text', () async {
    registerMyTvLicense();

    final licenses = await LicenseRegistry.licenses.toList();
    final myTvLicense = licenses
        .where((license) => license.packages.contains('MyTV'))
        .last;

    final paragraphs = myTvLicense.paragraphs
        .map((paragraph) => paragraph.text)
        .join('\n');

    expect(paragraphs, contains('PolyForm Noncommercial License 1.0.0'));
    expect(paragraphs, contains('## Acceptance'));
    expect(paragraphs, contains('## Definitions'));
    expect(paragraphs, contains(myTvRequiredNotice));
  });

  test('root license is bundled for Flutter', () async {
    final licenseText = await rootBundle.loadString('assets/legal/LICENSE');

    expect(licenseText, contains('PolyForm Noncommercial License 1.0.0'));
    expect(licenseText, contains(myTvRequiredNotice));
  });
}
