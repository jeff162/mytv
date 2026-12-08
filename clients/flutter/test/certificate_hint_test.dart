import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/https/certificate_hint.dart';
import 'package:mytv_flutter/src/update/web_build_update.dart';

void main() {
  test('only an HTTPS address hints that the certificate may have changed', () {
    expect(
      withCertificateHint("Couldn't reach the server.", onHttps: true),
      "Couldn't reach the server. $certificateChangedHint",
    );
    expect(
      withCertificateHint("Couldn't reach the server.", onHttps: false),
      "Couldn't reach the server.",
    );
    // A test runs natively, where no certificate is involved.
    expect(
      withCertificateHint("Couldn't reach the server."),
      "Couldn't reach the server.",
    );
  });

  test('a failed reload, only ever on the web, always gives the hint', () {
    expect(
      describeReloadFailure(
        const WebBuildDownloadError.unreachable(
          'https://tv.home.arpa:3001/main.dart.js',
        ),
        'tv.home.arpa:3001',
      ),
      "Couldn't reach the server at tv.home.arpa:3001. "
      '$certificateChangedHint',
    );
  });
}
