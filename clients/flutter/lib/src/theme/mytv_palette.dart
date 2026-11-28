// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import 'mytv_theme.dart';

/// The app's colors by role, so a widget asks for "card border" rather than
/// a fixed shade and the same widget works in light and dark.
///
/// - Light is the web look: each role's light value is the Tailwind shade the
///   ported widgets used, so light mode matches the web class by class.
/// - Dark follows the device rather than the web (see "Dark Mode" in
///   `docs/flutter-parity.md`): Apple's dark system colors on iPhone and Mac,
///   Material's dark scheme elsewhere. Retuning a dark color is a one-line
///   change here.
/// - Roles are split by their light shade where the web used two shades for
///   one kind of thing (`border` and `borderStrong`), so moving a widget to
///   roles never changes how it looks in light mode.
@immutable
class MyTvPalette extends ThemeExtension<MyTvPalette> {
  const MyTvPalette({
    required this.page,
    required this.surface,
    required this.surfaceMuted,
    required this.surfaceInset,
    required this.surfaceStrong,
    required this.segmentSelected,
    required this.border,
    required this.borderStrong,
    required this.text,
    required this.textHeading,
    required this.textStrong,
    required this.textMedium,
    required this.textSecondary,
    required this.textTertiary,
    required this.textFaint,
    required this.accent,
    required this.onAccent,
    required this.accentTint,
    required this.onAccentTint,
    required this.accentBorder,
    required this.accentFaint,
    required this.accentMuted,
    required this.accentStrong,
    required this.focus,
    required this.inverse,
    required this.onInverse,
    required this.danger,
    required this.onDanger,
    required this.dangerTint,
    required this.dangerBorder,
    required this.success,
    required this.onSuccess,
    required this.successTint,
    required this.successBorder,
    required this.successSoft,
    required this.positive,
    required this.onPositive,
    required this.positiveTint,
    required this.positiveBorder,
    required this.positiveSoft,
    required this.badge,
    required this.online,
    required this.warning,
    required this.warningEmphasis,
    required this.caution,
    required this.statusNew,
    required this.statusWatching,
    required this.statusCaughtUp,
    required this.statusCompleted,
    required this.statusNeutral,
    required this.statusUpcoming,
    required this.mediaTv,
    required this.mediaMovie,
    required this.shadowSm,
  });

  /// Behind everything (`bg-zinc-50`).
  final Color page;

  /// Cards, dialogs, bars and outlined buttons (`bg-white`).
  final Color surface;

  /// A filled spot on a surface: the profile circle, a poster placeholder,
  /// a segmented control's track (`bg-zinc-100`).
  final Color surfaceMuted;

  /// A field or tile set into a card or dialog (`bg-zinc-50`, with
  /// [border]).
  final Color surfaceInset;

  /// A heavier fill: a round cancel button, a disabled button
  /// (`bg-zinc-200`).
  final Color surfaceStrong;

  /// The selected segment on a [surfaceMuted] track. White in light; in dark
  /// it is lighter than the track, as both platforms draw it.
  final Color segmentSelected;

  /// Card and bar edges (`border-zinc-100`).
  final Color border;

  /// Dialog, field and outlined button edges, and divider rules
  /// (`border-zinc-200`).
  final Color borderStrong;

  /// Titles and main text (`text-zinc-900`).
  final Color text;

  /// Section headings (`text-zinc-800`).
  final Color textHeading;

  /// Field labels and outlined button text (`text-zinc-700`).
  final Color textStrong;

  /// Icons on a [surfaceMuted] button (`text-zinc-600`).
  final Color textMedium;

  /// Subtitles and descriptions (`text-zinc-500`).
  final Color textSecondary;

  /// Hints, inactive tabs and quiet icons (`text-zinc-400`).
  final Color textTertiary;

  /// The faintest icons and separators, like an idle trash button
  /// (`text-zinc-300`).
  final Color textFaint;

  /// Main buttons, links, focus and the selected tab (`indigo-600`).
  final Color accent;

  /// Text and icons on [accent].
  final Color onAccent;

  /// Icon tiles, soft accent buttons and hover (`bg-indigo-50`).
  final Color accentTint;

  /// Icons and text on [accentTint].
  final Color onAccentTint;

  /// Accent edges and rings (`indigo-100`).
  final Color accentBorder;

  /// A large quiet accent icon (`indigo-200`).
  final Color accentFaint;

  /// A softer accent for icons and a selected card's edge (`indigo-400`).
  final Color accentMuted;

  /// Text on [accentTint] that needs more weight than [onAccentTint], like
  /// a picked row's title (`indigo-700`).
  final Color accentStrong;

  /// A focused field's edge, an open picker, and spinners (`indigo-500`).
  final Color focus;

  /// A strong neutral button that stands out from the page
  /// (`bg-zinc-900`).
  final Color inverse;

  /// Text and icons on [inverse].
  final Color onInverse;

  /// Errors and confirmed deletes (`red-600`).
  final Color danger;

  /// Text and icons on [danger] and [badge].
  final Color onDanger;

  /// Error boxes and delete hover (`bg-red-50`).
  final Color dangerTint;

  /// Error box edges (`border-red-200`).
  final Color dangerBorder;

  /// Success text and icons (`green-600`).
  final Color success;

  /// Text on [success], like the household inbox's Accept button.
  final Color onSuccess;

  /// Success boxes (`bg-green-50`).
  final Color successTint;

  /// Success box edges (`border-green-200`).
  final Color successBorder;

  /// A calmer success box, like Update Progress's caught-up note
  /// (`bg-green-50 border-green-100 text-green-700`).
  final MyTvTint successSoft;

  /// New episodes, episodes remaining and Unarchive (`emerald-600`).
  final Color positive;

  /// Text on [positive].
  final Color onPositive;

  /// A tab with new episodes (`bg-emerald-50`).
  final Color positiveTint;

  /// A source tile that is in use (`border-emerald-300`).
  final Color positiveBorder;

  /// A calm emerald pill, like a restored show's badge
  /// (`bg-emerald-100 text-emerald-700`).
  final MyTvTint positiveSoft;

  /// Notification dots and counts (`red-500`).
  final Color badge;

  /// The connected-to-server dot (`emerald-500`).
  final Color online;

  /// A suspended source (`bg-amber-50 text-amber-600 border-amber-100`).
  final MyTvTint warning;

  /// A stronger amber edge, like a source tile waiting for its second tap
  /// (`border-amber-400`).
  final Color warningEmphasis;

  /// A nudge to reconsider, like the service picker's Override chip
  /// (`bg-orange-50 text-orange-500 border-orange-100`).
  final MyTvTint caution;

  /// Library status pills, after the web's `ShowList` badges.
  final MyTvTint statusNew;
  final MyTvTint statusWatching;
  final MyTvTint statusCaughtUp;
  final MyTvTint statusCompleted;
  final MyTvTint statusNeutral;
  final MyTvTint statusUpcoming;

  /// The TV and Movie badges on search results, after the web's
  /// `MediaTypeBadge` (`bg-blue-100 text-blue-700`, `bg-amber-100
  /// text-amber-700`).
  final MyTvTint mediaTv;
  final MyTvTint mediaMovie;

  /// Tailwind `shadow-sm` under cards and small buttons. Empty in dark,
  /// where the web drops it too and a shadow on a dark page only muddies it.
  final List<BoxShadow> shadowSm;

  /// The palette in [context]'s theme. Falls back to light, so a widget
  /// built under a bare `MaterialApp` (as most widget tests are) still draws.
  static MyTvPalette of(BuildContext context) =>
      Theme.of(context).extension<MyTvPalette>() ?? light;

  static const light = MyTvPalette(
    page: MyTvColors.zinc50,
    surface: Colors.white,
    surfaceMuted: MyTvColors.zinc100,
    surfaceInset: MyTvColors.zinc50,
    surfaceStrong: MyTvColors.zinc200,
    segmentSelected: Colors.white,
    border: MyTvColors.zinc100,
    borderStrong: MyTvColors.zinc200,
    text: MyTvColors.zinc900,
    textHeading: MyTvColors.zinc800,
    textStrong: MyTvColors.zinc700,
    textMedium: MyTvColors.zinc600,
    textSecondary: MyTvColors.zinc500,
    textTertiary: MyTvColors.zinc400,
    textFaint: MyTvColors.zinc300,
    accent: MyTvColors.indigo600,
    onAccent: Colors.white,
    accentTint: MyTvColors.indigo50,
    onAccentTint: MyTvColors.indigo600,
    accentBorder: MyTvColors.indigo100,
    accentFaint: MyTvColors.indigo200,
    accentMuted: MyTvColors.indigo400,
    accentStrong: MyTvColors.indigo700,
    focus: MyTvColors.indigo500,
    inverse: MyTvColors.zinc900,
    onInverse: Colors.white,
    danger: MyTvColors.red600,
    onDanger: Colors.white,
    dangerTint: MyTvColors.red50,
    dangerBorder: MyTvColors.red200,
    success: MyTvColors.green600,
    onSuccess: Colors.white,
    successTint: MyTvColors.green50,
    successBorder: MyTvColors.green200,
    successSoft: MyTvTint(
      background: MyTvColors.green50,
      foreground: MyTvColors.green700,
      border: MyTvColors.green100,
    ),
    positive: MyTvColors.emerald600,
    onPositive: Colors.white,
    positiveTint: MyTvColors.emerald50,
    positiveBorder: MyTvColors.emerald300,
    positiveSoft: MyTvTint(
      background: MyTvColors.emerald100,
      foreground: MyTvColors.emerald700,
    ),
    badge: MyTvColors.red500,
    online: MyTvColors.emerald500,
    warningEmphasis: MyTvColors.amber400,
    warning: MyTvTint(
      background: MyTvColors.amber50,
      foreground: MyTvColors.amber600,
      border: MyTvColors.amber100,
    ),
    caution: MyTvTint(
      background: MyTvColors.orange50,
      foreground: MyTvColors.orange500,
      border: MyTvColors.orange100,
    ),
    statusNew: MyTvTint(
      background: MyTvColors.amber100,
      foreground: MyTvColors.amber700,
    ),
    statusWatching: MyTvTint(
      background: MyTvColors.green100,
      foreground: MyTvColors.green700,
    ),
    statusCaughtUp: MyTvTint(
      background: MyTvColors.blue100,
      foreground: MyTvColors.blue700,
    ),
    statusCompleted: MyTvTint(
      background: MyTvColors.indigo100,
      foreground: MyTvColors.indigo700,
    ),
    statusNeutral: MyTvTint(
      background: MyTvColors.zinc100,
      foreground: MyTvColors.zinc700,
    ),
    statusUpcoming: MyTvTint(
      background: Color(0x80E0E7FF), // indigo-100 at 50%
      foreground: MyTvColors.indigo700,
      border: MyTvColors.indigo200,
    ),
    mediaTv: MyTvTint(
      background: MyTvColors.blue100,
      foreground: MyTvColors.blue700,
    ),
    mediaMovie: MyTvTint(
      background: MyTvColors.amber100,
      foreground: MyTvColors.amber700,
    ),
    shadowSm: myTvShadowSm,
  );

  /// Apple's dark system colors (UIKit's dark-appearance values for
  /// `systemBackground`, `label`, `separator`, `systemIndigo` and friends).
  /// Tints are the system color over the surface, as iOS draws them.
  static const appleDark = MyTvPalette(
    page: Color(0xFF000000),
    surface: Color(0xFF1C1C1E),
    surfaceMuted: Color(0xFF2C2C2E),
    surfaceInset: Color(0xFF2C2C2E),
    surfaceStrong: Color(0xFF3A3A3C),
    segmentSelected: Color(0xFF636366),
    border: Color(0xFF38383A),
    borderStrong: Color(0xFF48484A),
    text: Color(0xFFFFFFFF),
    textHeading: Color(0xFFFFFFFF),
    textStrong: Color(0xFFFFFFFF),
    textMedium: Color(0xB3EBEBF5),
    textSecondary: Color(0x99EBEBF5),
    // systemGray rather than tertiaryLabel, which is too dim for inactive
    // tabs on a black page.
    textTertiary: Color(0xFF8E8E93),
    textFaint: Color(0xFF636366),
    accent: Color(0xFF5E5CE6),
    onAccent: Color(0xFFFFFFFF),
    accentTint: Color(0x405E5CE6),
    onAccentTint: Color(0xFF7D7AFF),
    accentBorder: Color(0x735E5CE6),
    accentFaint: Color(0x995E5CE6),
    accentMuted: Color(0xFF7D7AFF),
    accentStrong: Color(0xFF7D7AFF),
    focus: Color(0xFF5E5CE6),
    inverse: Color(0xFFFFFFFF),
    onInverse: Color(0xFF000000),
    danger: Color(0xFFFF453A),
    onDanger: Color(0xFFFFFFFF),
    dangerTint: Color(0x33FF453A),
    dangerBorder: Color(0x66FF453A),
    success: Color(0xFF30D158),
    onSuccess: Color(0xFF000000),
    successTint: Color(0x3330D158),
    successBorder: Color(0x6630D158),
    successSoft: MyTvTint(
      background: Color(0x2630D158),
      foreground: Color(0xFF30D158),
      border: Color(0x4D30D158),
    ),
    positive: Color(0xFF30D158),
    // Black, because white on systemGreen is hard to read.
    onPositive: Color(0xFF000000),
    positiveTint: Color(0x3330D158),
    positiveBorder: Color(0x8030D158),
    positiveSoft: MyTvTint(
      background: Color(0x3330D158),
      foreground: Color(0xFF30D158),
    ),
    badge: Color(0xFFFF453A),
    online: Color(0xFF30D158),
    warningEmphasis: Color(0xFFFF9F0A),
    warning: MyTvTint(
      background: Color(0x26FF9F0A),
      foreground: Color(0xFFFF9F0A),
      border: Color(0x59FF9F0A),
    ),
    caution: MyTvTint(
      background: Color(0x26FF9F0A),
      foreground: Color(0xFFFF9F0A),
      border: Color(0x59FF9F0A),
    ),
    statusNew: MyTvTint(
      background: Color(0x33FF9F0A),
      foreground: Color(0xFFFF9F0A),
    ),
    statusWatching: MyTvTint(
      background: Color(0x3330D158),
      foreground: Color(0xFF30D158),
    ),
    statusCaughtUp: MyTvTint(
      background: Color(0x330A84FF),
      foreground: Color(0xFF409CFF),
    ),
    statusCompleted: MyTvTint(
      background: Color(0x405E5CE6),
      foreground: Color(0xFF7D7AFF),
    ),
    statusNeutral: MyTvTint(
      background: Color(0xFF2C2C2E),
      foreground: Color(0xB3EBEBF5),
    ),
    statusUpcoming: MyTvTint(
      background: Color(0x1F5E5CE6),
      foreground: Color(0xFF7D7AFF),
      border: Color(0x735E5CE6),
    ),
    mediaTv: MyTvTint(
      background: Color(0x330A84FF),
      foreground: Color(0xFF409CFF),
    ),
    mediaMovie: MyTvTint(
      background: Color(0x33FF9F0A),
      foreground: Color(0xFFFF9F0A),
    ),
    shadowSm: [],
  );

  /// Material 3's dark scheme from the app's indigo. Material has no green,
  /// amber or blue roles, so those use light Tailwind shades, which read
  /// well on its dark surfaces.
  static MyTvPalette materialDark(ColorScheme scheme) => MyTvPalette(
    page: scheme.surface,
    surface: scheme.surfaceContainer,
    surfaceMuted: scheme.surfaceContainerHighest,
    surfaceInset: scheme.surfaceContainerHigh,
    surfaceStrong: scheme.onSurface.withValues(alpha: 0.12),
    segmentSelected: scheme.secondaryContainer,
    border: scheme.outlineVariant,
    borderStrong: scheme.outline,
    text: scheme.onSurface,
    textHeading: scheme.onSurface,
    textStrong: scheme.onSurface,
    textMedium: scheme.onSurfaceVariant,
    textSecondary: scheme.onSurfaceVariant,
    textTertiary: scheme.outline,
    textFaint: scheme.outlineVariant,
    accent: scheme.primary,
    onAccent: scheme.onPrimary,
    accentTint: scheme.primaryContainer,
    onAccentTint: scheme.onPrimaryContainer,
    accentBorder: scheme.primary.withValues(alpha: 0.35),
    accentFaint: scheme.primary.withValues(alpha: 0.6),
    accentMuted: scheme.primary,
    accentStrong: scheme.onPrimaryContainer,
    focus: scheme.primary,
    inverse: scheme.inverseSurface,
    onInverse: scheme.onInverseSurface,
    danger: scheme.error,
    onDanger: scheme.onError,
    dangerTint: scheme.error.withValues(alpha: 0.15),
    dangerBorder: scheme.error.withValues(alpha: 0.4),
    success: MyTvColors.green500,
    onSuccess: MyTvColors.green950,
    successTint: MyTvColors.green500.withValues(alpha: 0.15),
    successBorder: MyTvColors.green500.withValues(alpha: 0.4),
    successSoft: MyTvTint.over(MyTvColors.green300, bordered: true),
    positive: MyTvColors.emerald300,
    onPositive: MyTvColors.emerald950,
    positiveTint: MyTvColors.emerald300.withValues(alpha: 0.15),
    positiveBorder: MyTvColors.emerald300.withValues(alpha: 0.6),
    positiveSoft: MyTvTint.over(MyTvColors.emerald300),
    badge: scheme.error,
    online: MyTvColors.emerald500,
    warningEmphasis: MyTvColors.amber300,
    warning: MyTvTint.over(MyTvColors.amber300, bordered: true),
    caution: MyTvTint.over(MyTvColors.orange300, bordered: true),
    statusNew: MyTvTint.over(MyTvColors.amber300),
    statusWatching: MyTvTint.over(MyTvColors.green300),
    statusCaughtUp: MyTvTint.over(MyTvColors.blue300),
    statusCompleted: MyTvTint(
      background: scheme.primaryContainer,
      foreground: scheme.onPrimaryContainer,
    ),
    statusNeutral: MyTvTint(
      background: scheme.surfaceContainerHighest,
      foreground: scheme.onSurfaceVariant,
    ),
    statusUpcoming: MyTvTint(
      background: scheme.primary.withValues(alpha: 0.08),
      foreground: scheme.primary,
      border: scheme.primary.withValues(alpha: 0.35),
    ),
    mediaTv: MyTvTint.over(MyTvColors.blue300),
    mediaMovie: MyTvTint.over(MyTvColors.amber300),
    shadowSm: const [],
  );

  @override
  MyTvPalette copyWith() => this;

  // MaterialApp fades between light and dark when the device switches, so
  // these fade with the Material colors rather than jumping.
  @override
  MyTvPalette lerp(MyTvPalette? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    MyTvTint tint(MyTvTint a, MyTvTint b) => MyTvTint.lerp(a, b, t);
    return MyTvPalette(
      page: c(page, other.page),
      surface: c(surface, other.surface),
      surfaceMuted: c(surfaceMuted, other.surfaceMuted),
      surfaceInset: c(surfaceInset, other.surfaceInset),
      surfaceStrong: c(surfaceStrong, other.surfaceStrong),
      segmentSelected: c(segmentSelected, other.segmentSelected),
      border: c(border, other.border),
      borderStrong: c(borderStrong, other.borderStrong),
      text: c(text, other.text),
      textHeading: c(textHeading, other.textHeading),
      textStrong: c(textStrong, other.textStrong),
      textMedium: c(textMedium, other.textMedium),
      textSecondary: c(textSecondary, other.textSecondary),
      textTertiary: c(textTertiary, other.textTertiary),
      textFaint: c(textFaint, other.textFaint),
      accent: c(accent, other.accent),
      onAccent: c(onAccent, other.onAccent),
      accentTint: c(accentTint, other.accentTint),
      onAccentTint: c(onAccentTint, other.onAccentTint),
      accentBorder: c(accentBorder, other.accentBorder),
      accentFaint: c(accentFaint, other.accentFaint),
      accentMuted: c(accentMuted, other.accentMuted),
      accentStrong: c(accentStrong, other.accentStrong),
      focus: c(focus, other.focus),
      inverse: c(inverse, other.inverse),
      onInverse: c(onInverse, other.onInverse),
      danger: c(danger, other.danger),
      onDanger: c(onDanger, other.onDanger),
      dangerTint: c(dangerTint, other.dangerTint),
      dangerBorder: c(dangerBorder, other.dangerBorder),
      success: c(success, other.success),
      onSuccess: c(onSuccess, other.onSuccess),
      successTint: c(successTint, other.successTint),
      successBorder: c(successBorder, other.successBorder),
      successSoft: tint(successSoft, other.successSoft),
      positive: c(positive, other.positive),
      onPositive: c(onPositive, other.onPositive),
      positiveTint: c(positiveTint, other.positiveTint),
      positiveBorder: c(positiveBorder, other.positiveBorder),
      positiveSoft: tint(positiveSoft, other.positiveSoft),
      badge: c(badge, other.badge),
      online: c(online, other.online),
      warning: tint(warning, other.warning),
      warningEmphasis: c(warningEmphasis, other.warningEmphasis),
      caution: tint(caution, other.caution),
      statusNew: tint(statusNew, other.statusNew),
      statusWatching: tint(statusWatching, other.statusWatching),
      statusCaughtUp: tint(statusCaughtUp, other.statusCaughtUp),
      statusCompleted: tint(statusCompleted, other.statusCompleted),
      statusNeutral: tint(statusNeutral, other.statusNeutral),
      statusUpcoming: tint(statusUpcoming, other.statusUpcoming),
      mediaTv: tint(mediaTv, other.mediaTv),
      mediaMovie: tint(mediaMovie, other.mediaMovie),
      shadowSm: BoxShadow.lerpList(shadowSm, other.shadowSm, t) ?? const [],
    );
  }
}

/// A tinted pill or box: its fill, its text and icon color, and an optional
/// edge.
@immutable
class MyTvTint {
  const MyTvTint({
    required this.background,
    required this.foreground,
    this.border,
  });

  /// [color] as the text over a faint fill of itself, the usual dark-mode
  /// treatment for a colored pill.
  MyTvTint.over(Color color, {bool bordered = false})
    : background = color.withValues(alpha: 0.16),
      foreground = color,
      border = bordered ? color.withValues(alpha: 0.35) : null;

  final Color background;
  final Color foreground;
  final Color? border;

  static MyTvTint lerp(MyTvTint a, MyTvTint b, double t) => MyTvTint(
    background: Color.lerp(a.background, b.background, t)!,
    foreground: Color.lerp(a.foreground, b.foreground, t)!,
    border: Color.lerp(a.border, b.border, t),
  );
}

/// Whether [platform] gets Apple's dark colors rather than Material's.
bool usesAppleDarkPalette(TargetPlatform platform) =>
    platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;

extension MyTvColorFade on Color {
  /// This color with its opacity scaled by [factor], for the web's `/50`
  /// style classes. Unlike `withValues(alpha:)` it keeps a dark palette's
  /// already see-through tints faint.
  Color faded(double factor) => withValues(alpha: a * factor);
}
