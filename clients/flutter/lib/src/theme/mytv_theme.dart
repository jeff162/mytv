// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'mytv_palette.dart';

export 'mytv_palette.dart';

/// Palette ported from the web client's Tailwind classes, so a Flutter
/// screen can be checked against the web one class by class. Names match
/// Tailwind (`zinc400` is `text-zinc-400`).
class MyTvColors {
  const MyTvColors._();

  static const indigo50 = Color(0xFFEEF2FF);
  static const indigo100 = Color(0xFFE0E7FF);
  static const indigo200 = Color(0xFFC7D2FE);
  static const indigo400 = Color(0xFF818CF8);
  static const indigo500 = Color(0xFF6366F1);
  static const indigo600 = Color(0xFF4F46E5);
  static const indigo700 = Color(0xFF4338CA);

  static const zinc50 = Color(0xFFFAFAFA);
  static const zinc100 = Color(0xFFF4F4F5);
  static const zinc200 = Color(0xFFE4E4E7);
  static const zinc300 = Color(0xFFD4D4D8);
  static const zinc400 = Color(0xFFA1A1AA);
  static const zinc500 = Color(0xFF71717A);
  static const zinc600 = Color(0xFF52525B);
  static const zinc700 = Color(0xFF3F3F46);
  static const zinc800 = Color(0xFF27272A);
  static const zinc900 = Color(0xFF18181B);

  static const emerald50 = Color(0xFFECFDF5);
  static const emerald100 = Color(0xFFD1FAE5);
  static const emerald300 = Color(0xFF6EE7B7);
  static const emerald500 = Color(0xFF10B981);
  static const emerald600 = Color(0xFF059669);
  static const emerald700 = Color(0xFF047857);
  static const emerald950 = Color(0xFF022C22);

  static const amber50 = Color(0xFFFFFBEB);
  static const amber100 = Color(0xFFFEF3C7);
  static const amber300 = Color(0xFFFCD34D);
  static const amber400 = Color(0xFFFBBF24);
  static const amber600 = Color(0xFFD97706);
  static const amber700 = Color(0xFFB45309);

  static const orange50 = Color(0xFFFFF7ED);
  static const orange100 = Color(0xFFFFEDD5);
  static const orange300 = Color(0xFFFDBA74);
  static const orange500 = Color(0xFFF97316);

  static const green50 = Color(0xFFF0FDF4);
  static const green100 = Color(0xFFDCFCE7);
  static const green200 = Color(0xFFBBF7D0);
  static const green300 = Color(0xFF86EFAC);
  static const green500 = Color(0xFF22C55E);
  static const green600 = Color(0xFF16A34A);
  static const green700 = Color(0xFF15803D);
  static const green950 = Color(0xFF052E16);

  static const blue100 = Color(0xFFDBEAFE);
  static const blue300 = Color(0xFF93C5FD);
  static const blue700 = Color(0xFF1D4ED8);

  static const yellow400 = Color(0xFFFACC15);
  static const yellow500 = Color(0xFFEAB308);

  static const red50 = Color(0xFFFEF2F2);
  static const red200 = Color(0xFFFECACA);
  static const red500 = Color(0xFFEF4444);
  static const red600 = Color(0xFFDC2626);
}

/// Tailwind `shadow-sm`. Material elevation shadows are much heavier than
/// the web's, so web-styled surfaces use this instead of `elevation`.
const myTvShadowSm = <BoxShadow>[
  BoxShadow(color: Color(0x0D000000), offset: Offset(0, 1), blurRadius: 2),
];

/// Tailwind `shadow-2xl`, for the web's centered dialogs.
const myTvShadow2xl = <BoxShadow>[
  BoxShadow(
    color: Color(0x40000000),
    offset: Offset(0, 25),
    blurRadius: 50,
    spreadRadius: -12,
  ),
];

/// The web's text field, with a border that turns to the accent while
/// focused. The defaults are the common `bg-white border-zinc-200
/// rounded-xl px-4 py-3`, and [inset] is the `bg-zinc-50 border-zinc-100`
/// field set into a card or dialog; callers pass their web field's radius
/// and padding.
InputDecoration myTvInputDecoration(
  BuildContext context, {
  String? hint,
  Widget? suffixIcon,
  bool inset = false,
  Color? borderColor,
  Color? fillColor,
  double radius = 12,
  EdgeInsetsGeometry contentPadding = const EdgeInsets.symmetric(
    horizontal: 16,
    vertical: 12,
  ),
  bool isDense = true,
}) {
  final palette = MyTvPalette.of(context);
  OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(radius),
    borderSide: BorderSide(color: color, width: width),
  );
  return InputDecoration(
    isDense: isDense,
    hintText: hint,
    hintStyle: TextStyle(color: palette.textTertiary),
    filled: true,
    fillColor: fillColor ?? (inset ? palette.surfaceInset : palette.surface),
    contentPadding: contentPadding,
    enabledBorder: border(
      borderColor ?? (inset ? palette.border : palette.borderStrong),
      1,
    ),
    focusedBorder: border(palette.focus, 2),
    suffixIcon: suffixIcon,
  );
}

/// The web's standard white card: `bg-white rounded-2xl shadow-sm border
/// border-zinc-100`.
class SurfaceCard extends StatelessWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.border),
        boxShadow: palette.shadowSm,
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// The web look, which light mode keeps.
ThemeData buildMyTvTheme() {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: MyTvColors.indigo600,
    primary: MyTvColors.indigo600,
    onPrimary: Colors.white,
    surface: MyTvColors.zinc50,
    onSurface: MyTvColors.zinc900,
  );
  const palette = MyTvPalette.light;
  return _buildTheme(
    colorScheme,
    palette,
    // The web's toggle: indigo when on, a pale bordered track when off.
    switchTheme: _switchTheme(
      onTrack: palette.accent,
      offTrack: palette.surfaceMuted,
      offThumb: Colors.white,
      offOutline: palette.borderStrong,
    ),
  );
}

/// Dark mode looks native to the device rather than like the web's dark
/// mode: Apple's dark colors on iPhone and Mac, Material's elsewhere.
ThemeData buildMyTvDarkTheme(TargetPlatform platform) {
  final material = ColorScheme.fromSeed(
    seedColor: MyTvColors.indigo600,
    brightness: Brightness.dark,
  );
  if (!usesAppleDarkPalette(platform)) {
    // Flutter's own Material switch is already the native look here.
    return _buildTheme(material, MyTvPalette.materialDark(material));
  }
  const palette = MyTvPalette.appleDark;
  // Material widgets that read the scheme directly (dialogs, menus,
  // switches, spinners) get Apple's grey surfaces and indigo too.
  final apple = material.copyWith(
    primary: palette.accent,
    onPrimary: palette.onAccent,
    primaryContainer: palette.accentTint,
    onPrimaryContainer: palette.onAccentTint,
    error: palette.danger,
    onError: palette.onDanger,
    surface: palette.page,
    onSurface: palette.text,
    onSurfaceVariant: palette.textSecondary,
    surfaceContainerLowest: palette.page,
    surfaceContainerLow: palette.surface,
    surfaceContainer: palette.surface,
    surfaceContainerHigh: palette.surfaceMuted,
    surfaceContainerHighest: palette.surfaceMuted,
    outline: palette.borderStrong,
    outlineVariant: palette.border,
  );
  return _buildTheme(
    apple,
    palette,
    // iOS's toggle: a white thumb on a grey track, with no outline.
    switchTheme: _switchTheme(
      onTrack: palette.accent,
      offTrack: palette.surfaceStrong,
      offThumb: Colors.white,
      offOutline: Colors.transparent,
    ),
  );
}

SwitchThemeData _switchTheme({
  required Color onTrack,
  required Color offTrack,
  required Color offThumb,
  required Color offOutline,
}) {
  bool on(Set<WidgetState> states) => states.contains(WidgetState.selected);
  return SwitchThemeData(
    thumbColor: WidgetStateProperty.resolveWith(
      (states) => on(states) ? Colors.white : offThumb,
    ),
    trackColor: WidgetStateProperty.resolveWith(
      (states) => on(states) ? onTrack : offTrack,
    ),
    trackOutlineColor: WidgetStateProperty.resolveWith(
      (states) => on(states) ? onTrack : offOutline,
    ),
  );
}

/// The web build's font: Roboto, carried in the app's assets (pubspec.yaml)
/// in the weights the app uses.
///
/// - Without it the web build asks for the platform's font, which a browser
///   page does not have (on an iPhone, Apple's system font), and draws with
///   fallback fonts, some downloaded from Google on first use. An installed
///   iPhone app once opened drawing digits from the emoji font that way, wide
///   and heavy ("3 0 0 2").
/// - Carried rather than downloaded, so an install that opens without an
///   internet connection still has it, and real bold and black weights
///   rather than ones drawn from the regular face.
/// - Native builds keep their platform's font.
const String? webFontFamily = kIsWeb ? 'Roboto' : null;

ThemeData _buildTheme(
  ColorScheme colorScheme,
  MyTvPalette palette, {
  SwitchThemeData? switchTheme,
}) {
  return ThemeData(
    fontFamily: webFontFamily,
    colorScheme: colorScheme,
    extensions: [palette],
    switchTheme: switchTheme,
    scaffoldBackgroundColor: palette.page,
    appBarTheme: AppBarTheme(
      backgroundColor: palette.page,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      color: palette.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.border),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? palette.accent
              : palette.textTertiary,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          color: states.contains(WidgetState.selected)
              ? palette.accent
              : palette.textTertiary,
        ),
      ),
    ),
  );
}
