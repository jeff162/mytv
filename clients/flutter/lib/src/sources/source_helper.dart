// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_models.dart';

class SourceHelper {
  const SourceHelper._();

  static String buildSubtitle(LocalSource source) {
    return [
      source.type,
      source.isActive ? 'active' : 'inactive',
      if (source.networkName != null && source.networkName!.isNotEmpty)
        source.networkName!,
      if (source.aliasForSourceId != null &&
          source.aliasForSourceId!.isNotEmpty)
        'alias:${source.aliasForSourceId!}',
      if (source.providedBySourceId != null &&
          source.providedBySourceId!.isNotEmpty)
        'provider:${source.providedBySourceId!}',
      if (source.suspendedAt != null && source.suspendedAt!.isNotEmpty)
        'suspended:${source.suspendedAt!}',
    ].join(' • ');
  }

  static String? normalizeOptionalValue(String? value) {
    if (value == null || value.trim().isEmpty) {
      return null;
    }
    return value.trim();
  }

  static bool isShowSuspended(LocalShow show, List<LocalSource> sources) {
    final serviceName = show.service?.trim();
    if (serviceName == null || serviceName.isEmpty) {
      return false;
    }

    final matchingSource = sources
        .where(
          (source) => source.name.toLowerCase() == serviceName.toLowerCase(),
        )
        .firstOrNull;
    return matchingSource != null && !matchingSource.isActive;
  }
}
