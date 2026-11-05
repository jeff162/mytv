/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { doesSourceDependOnSource, getSourceByServiceName } from './sourceGraph';
import type { Show, Source } from './types';
import { getNewReleaseBadge, hasNewContentSince } from './utils';

export type NewReleaseBadge = NonNullable<ReturnType<typeof getNewReleaseBadge>>;

// Turning a source back on restores the archived caught-up shows that
// depend on it (directly, through an alias, or as a channel it carries)
// and had something new air while it was off. Held to the `reactivation`
// section of test/fixtures/show-parity.json, as is Flutter's port.
export function getShowsToRestoreOnReactivation<T extends Show>(
  shows: T[],
  sources: Source[],
  source: Source,
): Array<{ show: T; badge: NewReleaseBadge }> {
  const suspendedSince = source.suspendedAt || source.updatedAt || null;
  return shows.flatMap((show) => {
    const direct = getSourceByServiceName(sources, show.service);
    if (!direct || !doesSourceDependOnSource(direct, source.id, sources)) return [];
    if (!(show.isArchived === 1 && show.status === 'caught-up')) return [];
    const badge = getNewReleaseBadge(show);
    if (!badge || !hasNewContentSince(show, suspendedSince)) return [];
    return [{ show, badge }];
  });
}
