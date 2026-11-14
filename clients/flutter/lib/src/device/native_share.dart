// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'browser.dart';

/// Whether this device has a share sheet worth opening.
///
/// Linux and older Windows only get a mailto link from share_plus, so they
/// keep Copy alone, as does a browser without a share sheet. This is an
/// intentional difference from the web app, which copies everywhere.
bool get nativeShareAvailable {
  if (kIsWeb) return browserHasShareSheet;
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
      // In a browser, a refused share would otherwise open an email; the
      // caller copies instead.
      ShareParams(
        text: text,
        subject: subject,
        sharePositionOrigin: origin,
        mailToFallbackEnabled: false,
      ),
    );
    return true;
  } catch (error) {
    debugPrint('Native share failed: $error');
    return false;
  }
}

/// Where [shareOrSaveFile] put the file.
sealed class FileDelivery {
  const FileDelivery();
}

/// The share sheet opened; the user picks where it goes.
class FileShared extends FileDelivery {
  const FileShared();
}

/// Saved straight to [path], where there is no share sheet (Linux).
class FileSaved extends FileDelivery {
  const FileSaved(this.path);

  final String path;
}

/// Hands a text file to the share sheet where there is one, as the web
/// hands an export to the browser's, so it can be saved to Files, Drive or
/// a message. In a browser with no share sheet, share_plus downloads the
/// file instead. Elsewhere it is saved to the Downloads folder (or the
/// documents folder when there is none). Throws if neither works.
Future<FileDelivery> shareOrSaveFile({
  required String fileName,
  required String contents,
  required String mimeType,
  required BuildContext anchor,
}) async {
  final bytes = Uint8List.fromList(utf8.encode(contents));
  if (kIsWeb || nativeShareAvailable) {
    final box = anchor.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, name: fileName, mimeType: mimeType)],
        fileNameOverrides: [fileName],
        sharePositionOrigin: origin,
      ),
    );
    return const FileShared();
  }
  final directory =
      await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
  final file = File('${directory.path}${Platform.pathSeparator}$fileName');
  await file.writeAsBytes(bytes, flush: true);
  return FileSaved(file.path);
}
