// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// A starting device name taken from the browser, because a web page cannot
/// read the device's own name. Null when the browser gives no useful hint.
String? browserDeviceName() {
  final navigator = web.window.navigator;
  final agent = navigator.userAgent;
  if (agent.contains('iPhone')) return 'iPhone';
  // iPads ask for desktop pages, so Safari reports a Mac; only the touch
  // screen tells them apart.
  if (agent.contains('iPad') ||
      (navigator.platform == 'MacIntel' && navigator.maxTouchPoints > 1)) {
    return 'iPad';
  }
  if (agent.contains('Android')) return 'Android';
  return null;
}

/// Whether the browser has a share sheet. Desktop Firefox, for one, has
/// none, so its users get Copy alone, as on Linux.
bool get browserHasShareSheet =>
    (web.window.navigator as JSObject).has('share');
