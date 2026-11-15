/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// A profile's picture is its initials on a colored tile, drawn by each
// client from two profile fields rather than fetched as an image, so it
// works offline and reveals the name to no outside service:
// - `initials`: up to two characters the user chose, or null to take them
//   from the name, so a rename updates them.
// - `color`: six hex digits, normally one of PROFILE_COLORS. Null (a
//   profile from before the field) draws in DEFAULT_PROFILE_COLOR.
// Flutter has the same rules (`profile_avatar.dart`), held together by
// test/fixtures/profile-avatar.json.

export const PROFILE_COLORS = [
  { name: "Pink", hex: "ad1457" },
  { name: "Purple", hex: "6a1b9a" },
  { name: "Indigo", hex: "283593" },
  { name: "Blue", hex: "0277bd" },
  { name: "Teal", hex: "00695c" },
  { name: "Green", hex: "2e7d32" },
  { name: "Orange", hex: "ef6c00" },
  { name: "Slate", hex: "37474f" },
] as const;

export const DEFAULT_PROFILE_COLOR = "283593";

const MAX_INITIALS = 2;

/** A random color from the palette, for a new profile nobody picked one for. */
export function randomProfileColor(): string {
  return PROFILE_COLORS[Math.floor(Math.random() * PROFILE_COLORS.length)].hex;
}

/**
 * Initials taken from a name: the first letter of its first and last
 * words. Letters are whole characters (code points), so an accented or
 * non-Latin letter is not split.
 */
export function initialsFromName(name: string): string {
  const words = name.trim().split(/\s+/).filter(Boolean);
  if (words.length === 0) return "?";
  const first = Array.from(words[0])[0];
  const last = words.length > 1 ? Array.from(words[words.length - 1])[0] : "";
  return (first + last).toUpperCase();
}

/** The initials a profile shows: its own, or the ones from its name. */
export function displayInitials(profile: { name: string; initials?: string | null }): string {
  return profile.initials || initialsFromName(profile.name);
}

/** The color a profile draws in, with a leading `#`. */
export function displayColor(profile: { color?: string | null }): string {
  return `#${profile.color || DEFAULT_PROFILE_COLOR}`;
}

/**
 * The stored form of initials a user typed: trimmed and uppercased, null
 * when empty. Returns undefined when there are more than two characters,
 * which the server refuses.
 */
export function normalizeInitials(value: string): string | null | undefined {
  const trimmed = value.trim().toUpperCase();
  if (!trimmed) return null;
  return Array.from(trimmed).length <= MAX_INITIALS ? trimmed : undefined;
}

/** The stored form of a color: six hex digits, lowercase, or undefined if it is not one. */
export function normalizeColor(value: string): string | undefined {
  const hex = value.trim().replace(/^#/, "").toLowerCase();
  return /^[0-9a-f]{6}$/.test(hex) ? hex : undefined;
}
