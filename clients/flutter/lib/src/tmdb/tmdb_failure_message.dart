// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../scheduler/task_error_policy.dart';
import 'tmdb_service.dart';

/// What to say when a TMDB request the user waits for fails, instead of the
/// raw error. A missing or refused key is said plainly, since the user can
/// put that right in Local Configuration. [canEnterManually] where the title
/// can be typed instead.
String tmdbFailureMessage(Object error, {bool canEnterManually = false}) {
  final orManually = canEnterManually ? ', or enter the title manually' : '';
  final stillManually = canEnterManually
      ? ' You can still enter the title manually.'
      : ' Try again later.';
  if (error is TmdbServiceException) {
    if (error.keyMissing) {
      return 'No TMDB API key on this device. Add one in Local '
          'Configuration to search$orManually.';
    }
    // TMDB answers 401 for a key it does not accept.
    if (error.statusCode == 401) {
      return "TMDB didn't accept this device's API key. Check it in Local "
          'Configuration$orManually.';
    }
  }
  return TaskErrorPolicy.isLikelyOfflineError(error)
      ? "Can't reach TMDB.$stillManually"
      : 'TMDB search failed.$stillManually';
}
