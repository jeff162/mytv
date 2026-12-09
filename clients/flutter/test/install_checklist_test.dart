import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mytv_flutter/src/generated/certificate_panel_text.dart';
import 'package:mytv_flutter/src/https/install_checklist.dart';
import 'package:mytv_flutter/src/https/server_certificate.dart';
import 'package:mytv_flutter/src/theme/web_widgets.dart';

final _certificate = ServerCertificate(
  name: 'Caddy Local Authority - 2026 ECC Root',
  sha256: 'AB:CD',
  sha1: '12:34',
  expires: DateTime.utc(2036, 10, 14),
  downloadUrl: Uri.parse(
    'https://tv.home.arpa:3001/api/https/caddy-root-certificate',
  ),
);

final _iphone = CertificatePanelText.devices.firstWhere(
  (device) => device.id == 'iphone',
);

void main() {
  var openedPanel = 0;
  var usedBrowser = 0;

  Future<void> pumpChecklist(
    WidgetTester tester, {
    required ServerCertificate? certificate,
  }) {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    openedPanel = 0;
    usedBrowser = 0;
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InstallChecklist(
            certificate: certificate,
            onOpenCertificatePanel: () => openedPanel++,
            onUseInBrowser: () => usedBrowser++,
            deviceId: 'iphone',
          ),
        ),
      ),
    );
  }

  double top(WidgetTester tester, Finder finder) =>
      tester.getTopLeft(finder).dy;

  testWidgets('the certificate comes first, then reopening the page, then '
      'opening or installing MyTV', (tester) async {
    await pumpChecklist(tester, certificate: _certificate);

    final certificateButton = find.byType(WideButton);
    final reopen = find.text(CertificatePanelText.reopen);
    final install = find.textContaining(_iphone.install);
    expect(certificateButton, findsOneWidget);
    expect(reopen, findsOneWidget);
    expect(install, findsOneWidget);
    expect(top(tester, certificateButton), lessThan(top(tester, reopen)));
    expect(top(tester, reopen), lessThan(top(tester, install)));

    await tester.tap(certificateButton);
    expect(openedPanel, 1);
  });

  testWidgets('with no certificate to install, the list starts at installing '
      'MyTV', (tester) async {
    await pumpChecklist(tester, certificate: null);

    expect(find.byType(WideButton), findsNothing);
    expect(find.text(CertificatePanelText.reopen), findsNothing);
    expect(find.textContaining(_iphone.install), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsNothing);
  });

  testWidgets('MyTV can still be used in the browser tab', (tester) async {
    await pumpChecklist(tester, certificate: _certificate);

    await tester.tap(find.byType(TextButton));
    expect(usedBrowser, 1);
    expect(openedPanel, 0);
  });
}
