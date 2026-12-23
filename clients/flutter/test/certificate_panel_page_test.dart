import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mytv_flutter/src/generated/certificate_panel_text.dart';
import 'package:mytv_flutter/src/https/certificate_panel_page.dart';
import 'package:mytv_flutter/src/https/server_certificate.dart';

final _downloadUrl = Uri.parse(
  'http://tv.home.arpa:3000/api/https/caddy-root-certificate',
);

final _certificate = ServerCertificate(
  name: 'Caddy Local Authority - 2026 ECC Root',
  sha256: 'AB:CD',
  sha1: '12:34',
  expires: DateTime.utc(2036, 10, 14),
  downloadUrl: _downloadUrl,
);

CertificateDeviceText _device(String id) =>
    CertificatePanelText.devices.firstWhere((device) => device.id == id);

void main() {
  Future<void> pumpPanel(
    WidgetTester tester, {
    required bool forInstall,
    ServerCertificate? certificate,
  }) {
    // Tall enough for the whole page, so nothing is left unbuilt below.
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      MaterialApp(
        home: CertificatePanelPage(
          certificate: certificate ?? _certificate,
          forInstall: forInstall,
        ),
      ),
    );
  }

  test('the certificate is read from the answer of GET /api/https', () {
    final parsed = ServerCertificate.parse({
      'name': 'Caddy Local Authority - 2026 ECC Root',
      'sha256': 'AB:CD',
      'sha1': '12:34',
      'expires': '2036-10-14T03:30:30.000Z',
    }, downloadUrl: _downloadUrl);
    expect(parsed?.expires, DateTime.utc(2036, 10, 14, 3, 30, 30));
    expect(parsed?.changed, isFalse);
    final changed = ServerCertificate.parse({
      'name': 'Caddy Local Authority - 2026 ECC Root',
      'sha256': 'AB:CD',
      'sha1': '12:34',
      'expires': '2036-10-14T03:30:30.000Z',
      'changed': true,
    }, downloadUrl: _downloadUrl);
    expect(changed?.changed, isTrue);
    // No Caddy authority, or not that shape.
    expect(ServerCertificate.parse(null, downloadUrl: _downloadUrl), isNull);
    expect(
      ServerCertificate.parse({'name': 'x'}, downloadUrl: _downloadUrl),
      isNull,
    );
  });

  test('the web build\'s address is read beside the certificate', () {
    final both = ServerHttps.parse({
      'certificate': {
        'name': 'Caddy Local Authority - 2026 ECC Root',
        'sha256': 'AB:CD',
        'sha1': '12:34',
        'expires': '2036-10-14T03:30:30.000Z',
      },
      'flutterWebAddress': 'https://tv.home.arpa:3001',
      'serverBuild': 'MyTV 0.6.0, build e96440b',
    }, downloadUrl: _downloadUrl);
    expect(both?.certificate?.sha256, 'AB:CD');
    expect(both?.flutterWebAddress, 'https://tv.home.arpa:3001');
    expect(both?.serverBuild, 'MyTV 0.6.0, build e96440b');
    // An address with no certificate: a Caddy whose certificates devices
    // already trust.
    final addressOnly = ServerHttps.parse({
      'certificate': null,
      'flutterWebAddress': 'https://tv.home.arpa:3001',
    }, downloadUrl: _downloadUrl);
    expect(addressOnly?.certificate, isNull);
    expect(addressOnly?.flutterWebAddress, 'https://tv.home.arpa:3001');
    final neither = ServerHttps.parse({
      'certificate': null,
      'flutterWebAddress': null,
    }, downloadUrl: _downloadUrl);
    expect(neither?.flutterWebAddress, isNull);
    expect(
      ServerHttps.parse('not an answer', downloadUrl: _downloadUrl),
      isNull,
    );
  });

  test('each kind of device starts at its own steps', () {
    expect(defaultCertificateDeviceId(TargetPlatform.iOS), 'iphone');
    expect(defaultCertificateDeviceId(TargetPlatform.android), 'android');
    expect(defaultCertificateDeviceId(TargetPlatform.windows), 'windows');
    expect(defaultCertificateDeviceId(TargetPlatform.macOS), 'mac');
    expect(defaultCertificateDeviceId(TargetPlatform.linux), 'linux');
    final ids = {for (final device in CertificatePanelText.devices) device.id};
    for (final platform in TargetPlatform.values) {
      expect(ids, contains(defaultCertificateDeviceId(platform)));
    }
  });

  testWidgets('the panel shows this device\'s steps, and another kind\'s when '
      'chosen', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await pumpPanel(tester, forInstall: true);
      expect(find.text(_device('iphone').steps.last), findsOneWidget);
      expect(find.text(_device('android').steps.last), findsNothing);

      await tester.tap(find.text(_device('iphone').name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_device('android').name).last);
      await tester.pumpAndSettle();
      expect(find.text(_device('android').steps.last), findsOneWidget);
      expect(find.text(_device('iphone').steps.last), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('installing MyTV is part of the steps only before it is '
      'installed', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await pumpPanel(tester, forInstall: true);
      expect(find.text(_device('iphone').install), findsOneWidget);
      await pumpPanel(tester, forInstall: false);
      expect(find.text(_device('iphone').install), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('an iPhone\'s steps open the server\'s address in Safari or '
      'copy it', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await pumpPanel(tester, forInstall: true);
      expect(find.text('http://tv.home.arpa:3000/'), findsOneWidget);
      expect(find.text(CertificatePanelText.openInSafari), findsOneWidget);
      await tester.tap(find.text(CertificatePanelText.copyAddress));
      await tester.pump();
      expect(copied, 'http://tv.home.arpa:3000/');
      expect(find.text(CertificatePanelText.addressCopied), findsOneWidget);

      // Other devices' steps have no such button.
      await tester.tap(find.text(_device('iphone').name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_device('android').name).last);
      await tester.pumpAndSettle();
      expect(find.text(CertificatePanelText.copyAddress), findsNothing);
      expect(find.text(CertificatePanelText.openInSafari), findsNothing);
      expect(find.text(CertificatePanelText.addressCopied), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('the panel says the certificate is new only while the server '
      'reports a change', (tester) async {
    await pumpPanel(tester, forInstall: true);
    expect(find.text(CertificatePanelText.changedNote), findsNothing);
    await pumpPanel(
      tester,
      forInstall: true,
      certificate: ServerCertificate(
        name: _certificate.name,
        sha256: _certificate.sha256,
        sha1: _certificate.sha1,
        expires: _certificate.expires,
        downloadUrl: _downloadUrl,
        changed: true,
      ),
    );
    expect(find.text(CertificatePanelText.changedNote), findsOneWidget);
  });
}
