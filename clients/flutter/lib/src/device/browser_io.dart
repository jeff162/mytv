// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

/// A starting device name taken from the browser. Native builds use the
/// host name instead.
String? browserDeviceName() => null;

/// Whether the browser has a share sheet.
bool get browserHasShareSheet => false;

/// Whether MyTV runs as an installed app. A native build always does.
bool get runningAsInstalledApp => true;

/// Whether this device keeps the app's storage until the user removes it.
/// A native app's storage is its own, so always.
Future<bool> requestPersistentStorage() async => true;
