// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/foundation.dart';

/// Why a server that is running may still be out of reach, and where to go.
/// A browser reports a certificate it does not trust exactly as it reports a
/// server that is down, and an installed web app opens from its saved files
/// either way, so after the server's certificate changes nothing else gives a
/// clue. The Set Up Another Device code leads to the certificate panel.
const certificateChangedHint =
    'If the server is running, its certificate may have changed: scan the '
    'code from Set Up Another Device.';

/// [message], saying the server could not be reached, followed by
/// [certificateChangedHint] in the web build on an HTTPS address ([onHttps]),
/// the only place a certificate stands between this device and the server.
/// Only for Settings' Sync and About's Reload app, where someone goes to find
/// out why the app is not connecting: being offline is normal for the
/// installed app, so its other messages do not bring the certificate up.
String withCertificateHint(String message, {bool? onHttps}) {
  final https = onHttps ?? (kIsWeb && Uri.base.scheme == 'https');
  return https ? '$message $certificateChangedHint' : message;
}
