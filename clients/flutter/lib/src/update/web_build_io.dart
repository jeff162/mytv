// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'web_build_update.dart';

/// The build the server holds. A native build has none.
Future<ServedBuild?> fetchServedBuild() async => null;

/// Reloads into the server's build. A native build cannot.
Future<void> reloadToServedBuild() async {}
