/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import type { Profile } from "./types";

export function profileDisplayLabel(profile: Profile, profiles: Profile[]): string {
  const owner = profileOwnerLabel(profile);
  if (owner) return `${profile.name} - ${owner}`;

  const duplicateNames = duplicateProfileNames(profiles);
  const key = profile.name.trim().toLowerCase();
  if (!duplicateNames.has(key)) return profile.name;

  return `${profile.name} - Server`;
}

function duplicateProfileNames(profiles: Profile[]): Set<string> {
  const counts = new Map<string, number>();
  for (const profile of profiles) {
    const key = profile.name.trim().toLowerCase();
    counts.set(key, (counts.get(key) ?? 0) + 1);
  }

  return new Set([...counts.entries()].filter(([, count]) => count > 1).map(([name]) => name));
}

function profileOwnerLabel(profile: Profile): string | null {
  if (profile.ownerKind !== "device") return null;
  return profile.ownerDeviceName?.trim() || "Device profile";
}
