// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'session_models.dart';

// A profile's picture is its initials on a colored tile, drawn from two
// profile fields rather than fetched as an image, so it works offline:
// - `initials`: up to two characters the user chose, or null to take them
//   from the name, so a rename updates them.
// - `color`: six hex digits, normally one of [profileColors]. Null (a
//   profile from before the field) draws in [defaultProfileColor].
// The web has the same rules (`src/lib/profileAvatar.ts`), held together by
// test/fixtures/profile-avatar.json.

/// The colors offered for a profile, as the web's picker names them.
const profileColors = <({String name, String hex})>[
  (name: 'Pink', hex: 'ad1457'),
  (name: 'Purple', hex: '6a1b9a'),
  (name: 'Indigo', hex: '283593'),
  (name: 'Blue', hex: '0277bd'),
  (name: 'Teal', hex: '00695c'),
  (name: 'Green', hex: '2e7d32'),
  (name: 'Orange', hex: 'ef6c00'),
  (name: 'Slate', hex: '37474f'),
];

const defaultProfileColor = '283593';

const _maxInitials = 2;

/// A random color from the palette, for a new profile nobody picked one for.
String randomProfileColor() =>
    profileColors[Random().nextInt(profileColors.length)].hex;

/// Initials taken from a name: the first letter of its first and last
/// words. Letters are whole characters (code points, as the web counts
/// them), so an accented or non-Latin letter is not split.
String initialsFromName(String name) {
  final words = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) return '?';
  String firstLetter(String word) => String.fromCharCode(word.runes.first);
  final last = words.length > 1 ? firstLetter(words.last) : '';
  return (firstLetter(words.first) + last).toUpperCase();
}

/// The initials [profile] shows: its own, or the ones from its name.
String displayInitials(AppProfile profile) {
  final initials = profile.initials;
  return initials != null && initials.isNotEmpty
      ? initials
      : initialsFromName(profile.name);
}

/// The color [profile] draws in.
Color displayColor(AppProfile profile) {
  final hex = normalizeProfileColor(profile.color ?? '') ?? defaultProfileColor;
  return Color(0xFF000000 | int.parse(hex, radix: 16));
}

/// Whether typed initials are short enough to keep: the server refuses more
/// than two characters.
bool profileInitialsFit(String value) =>
    value.trim().runes.length <= _maxInitials;

/// The stored form of initials a user typed: trimmed and uppercased, null
/// when empty. Check [profileInitialsFit] first.
String? normalizeProfileInitials(String value) {
  final trimmed = value.trim().toUpperCase();
  return trimmed.isEmpty ? null : trimmed;
}

/// The stored form of a color: six hex digits, lowercase, or null if it is
/// not one.
String? normalizeProfileColor(String value) {
  final hex = value.trim().replaceFirst(RegExp('^#'), '').toLowerCase();
  return RegExp(r'^[0-9a-f]{6}$').hasMatch(hex) ? hex : null;
}

/// [profile]'s picture: its initials in white on its color, in a circle
/// unless [borderRadius] is given.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({
    super.key,
    required this.profile,
    required this.size,
    this.borderRadius,
  });

  final AppProfile profile;
  final double size;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: displayColor(profile),
          shape: radius == null ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: radius,
        ),
        child: Text(
          displayInitials(profile),
          maxLines: 1,
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: size * 0.4,
          ),
        ),
      ),
    );
  }
}
