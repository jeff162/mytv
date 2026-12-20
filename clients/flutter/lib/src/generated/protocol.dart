// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin
// Generated from shared/protocol.json by `npm run gen:shared-messages`.
// Do not edit by hand.

/// The API protocol this build speaks, sent on every request
/// (src/lib/protocol.ts says when the version goes up).
abstract final class ApiProtocol {
  static const version = 5;
  static const header = "x-mytv-protocol";

  /// As shared/protocol.json holds it, for the test that checks this file
  /// against it.
  static Map<String, Object> toJson() => {'version': version, 'header': header};
}
