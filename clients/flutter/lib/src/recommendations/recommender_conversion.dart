// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// The one-time conversion of recommenders kept as text into recommender
// rows: a recommendation's free-text recommender and the "Recommended by"
// line Accept used to write into a show's notes. Used by local database
// version 11 and by restoring a backup older than format 6. The server's
// `src/lib/recommenderConversion.ts`; both are held to the same results by
// test/fixtures/recommender-conversion.json. Nothing writes the old text
// any more, so these rules describe data already stored and must not
// change.

/// The names in a free-text recommender. Imports joined several with ", ",
/// so the text is split on commas; a name repeated, ignoring case, counts
/// once.
List<String> splitRecommenderNames(String? text) {
  final names = <String>[];
  for (final part in (text ?? '').split(',')) {
    final name = part.trim();
    if (name.isNotEmpty &&
        !names.any((n) => n.toLowerCase() == name.toLowerCase())) {
      names.add(name);
    }
  }
  return names;
}

const _acceptPrefix = 'Recommended by ';

/// A show's notes as Accept wrote them, `Recommended by NAME`, then the
/// recommendation's notes in quotes after a blank line when it had some,
/// then a newline, and then whatever the user typed after. Returns the
/// names and the notes without the line and with the quotes taken off;
/// notes that do not start that way come back unchanged with no names. The
/// quoted part ends at the first quote that ends a line, or at a quote that
/// ends the notes.
({List<String> names, String? comments}) convertAcceptNotes(String? comments) {
  if (comments == null || !comments.startsWith(_acceptPrefix)) {
    return (names: const [], comments: comments);
  }
  final lineEnd = comments.indexOf('\n');
  final names = splitRecommenderNames(
    comments.substring(_acceptPrefix.length, lineEnd < 0 ? null : lineEnd),
  );
  if (names.isEmpty) return (names: const [], comments: comments);

  var rest = lineEnd < 0 ? '' : comments.substring(lineEnd + 1);
  if (rest.startsWith('\n"')) {
    final quoted = rest.substring(2);
    final close = quoted.indexOf('"\n');
    if (close >= 0) {
      rest = '${quoted.substring(0, close)}\n${quoted.substring(close + 2)}';
    } else if (quoted.endsWith('"')) {
      rest = quoted.substring(0, quoted.length - 1);
    }
  }
  final kept = rest
      .replaceFirst(RegExp(r'^\n+'), '')
      .replaceFirst(RegExp(r'\s+$'), '');
  return (names: names, comments: kept.isEmpty ? null : kept);
}
