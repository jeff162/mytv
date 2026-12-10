// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// A show's rating is out of 3: 1 not for me, 2 OK, 3 liked it, with 0 or
// null as unrated. The web has the same rules (src/lib/showRating.ts), and
// the server refuses any other value, so a change carrying one never syncs.

const maxRating = 3;

const _ratingLabels = {1: 'Not for me', 2: 'OK', 3: 'Liked it'};

String? ratingLabel(int? rating) => _ratingLabels[rating];

/// The rating after tapping [star]: the current rating's star clears it.
int nextRating(int current, int star) => current == star ? 0 : star;

/// True for null and the whole numbers 0 to [maxRating].
bool isValidRating(Object? value) =>
    value == null ||
    (value is num &&
        value == value.roundToDouble() &&
        value >= 0 &&
        value <= maxRating);
