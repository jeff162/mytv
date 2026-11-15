/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { displayColor, displayInitials } from "../lib/profileAvatar";

/**
 * A profile's picture: its initials in white on its color. The caller
 * sets the size, shape and font size through `className`, since the
 * header circle and the chooser's tiles differ.
 */
export default function ProfileAvatar({
  profile,
  className,
}: {
  profile: { name: string; initials?: string | null; color?: string | null };
  className: string;
}) {
  return (
    <div
      aria-hidden="true"
      className={`flex items-center justify-center font-semibold text-white select-none ${className}`}
      style={{ backgroundColor: displayColor(profile) }}
    >
      {displayInitials(profile)}
    </div>
  );
}
