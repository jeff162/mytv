// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:share_plus/share_plus.dart';

/// Whether this device has a share sheet worth opening.
///
/// Linux and older Windows only get a mailto link from share_plus, so they
/// keep Copy alone. This is an intentional difference from the web, which
/// copies everywhere.
bool get nativeShareAvailable {
  if (kIsWeb) return false;
  return switch (defaultTargetPlatform) {
    TargetPlatform.android ||
    TargetPlatform.iOS ||
    TargetPlatform.macOS ||
    TargetPlatform.windows => true,
    _ => false,
  };
}

/// Opens the share sheet with [text]. [anchor] is the tapped widget's
/// context: iPads and Macs draw the sheet as a popover pointing at it.
///
/// Returns false when the sheet could not open, so the caller can copy
/// instead. Closing the sheet without sharing still counts as opened.
Future<bool> shareTextNatively(
  String text, {
  required BuildContext anchor,
  String? subject,
}) async {
  final box = anchor.findRenderObject();
  final origin = box is RenderBox && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;
  try {
    // A result of `unavailable` means the sheet opened but the platform
    // does not say what the user picked, so it is not a failure.
    await SharePlus.instance.share(
      ShareParams(text: text, subject: subject, sharePositionOrigin: origin),
    );
    return true;
  } catch (error) {
    debugPrint('Native share failed: $error');
    return false;
  }
}
