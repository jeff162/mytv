/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// A show's rating is out of 3: 1 not for me, 2 OK, 3 liked it. Unrated is
// 0 or null; both are stored, and both read as unrated everywhere. Five
// points were more precision than the rating is used for, and a label
// beside the stars keeps one star from reading as "terrible". The server
// refuses anything else from every entry point, so no client can store a
// rating the dialog cannot show. Flutter has the same rules
// (`show_rating.dart`).

export const MAX_RATING = 3;

const RATING_LABELS: Record<number, string> = {
  1: "Not for me",
  2: "OK",
  3: "Liked it",
};

/** True for null and the whole numbers 0 to MAX_RATING. */
export function isValidRating(value: unknown): boolean {
  return (
    value === null ||
    (Number.isInteger(value) && (value as number) >= 0 && (value as number) <= MAX_RATING)
  );
}

export function ratingLabel(rating: number | null | undefined): string | null {
  return rating ? (RATING_LABELS[rating] ?? null) : null;
}

/** The rating after clicking `star`: the current rating's star clears it. */
export function nextRating(current: number | null | undefined, star: number): number {
  return current === star ? 0 : star;
}

export const RATING_FORMAT_ERROR = `rating must be a whole number from 0 to ${MAX_RATING}`;
