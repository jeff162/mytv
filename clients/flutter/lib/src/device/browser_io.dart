// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

/// A starting device name taken from the browser. Native builds use the
/// host name instead.
String? browserDeviceName() => null;

/// Whether the browser has a share sheet.
bool get browserHasShareSheet => false;
