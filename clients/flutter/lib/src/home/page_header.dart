// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../theme/mytv_theme.dart';

/// In-page header matching the web `PageHeader`: profile button, italic
/// title, small tracked subtitle, and optional actions on the right. It
/// scrolls with the page instead of living in an app bar, like the web.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.leading,
    this.titleAction,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget? leading;

  /// A small control placed right after the title, like the web Library's
  /// Manage Sources button.
  final Widget? titleAction;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (leading != null) ...[
            Padding(padding: const EdgeInsets.only(top: 4), child: leading),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 24,
                          height: 1.33,
                          fontWeight: FontWeight.w700,
                          fontStyle: FontStyle.italic,
                          letterSpacing: -0.6,
                          color: palette.text,
                        ),
                      ),
                    ),
                    if (titleAction != null) ...[
                      const SizedBox(width: 8),
                      titleAction!,
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 16), trailing!],
        ],
      ),
    );
  }
}

/// The small square icon buttons the web puts at the right of a page header
/// (`p-1.5 rounded-lg`). Each page picks the colors its web counterpart uses;
/// with none given it is the accent-tinted button.
class PageIconButton extends StatelessWidget {
  const PageIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.background,
    this.foreground,
    this.border,
    this.iconSize = 18,
    this.shadow = false,
    this.busy = false,
  }) : outlined = false;

  /// The web's white bordered variant, used for Library's Manage Sources and
  /// Settings' Refresh.
  const PageIconButton.outlined({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.busy = false,
  }) : background = null,
       foreground = null,
       border = null,
       outlined = true,
       iconSize = 14,
       shadow = true;

  final IconData icon;
  final String tooltip;

  /// Null disables the button.
  final VoidCallback? onPressed;
  final Color? background;
  final Color? foreground;
  final Color? border;

  /// The surface-colored, bordered look of [PageIconButton.outlined].
  final bool outlined;
  final double iconSize;

  /// Tailwind `shadow-sm`, which the web gives only to some of these buttons.
  final bool shadow;

  /// Shows a spinner in place of the icon, as the web's `Loader2` does.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final background =
        this.background ?? (outlined ? palette.surface : palette.accentTint);
    final foreground =
        this.foreground ??
        (outlined ? palette.textTertiary : palette.onAccentTint);
    final border = this.border ?? (outlined ? palette.border : null);
    return Tooltip(
      message: tooltip,
      child: DecoratedBox(
        // The color sits on the box, not the Material, so it does not paint
        // over the border.
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(8),
          border: border == null ? null : Border.all(color: border),
          boxShadow: shadow ? palette.shadowSm : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: busy
                  ? SizedBox.square(
                      dimension: iconSize,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: foreground,
                      ),
                    )
                  : Icon(icon, size: iconSize, color: foreground),
            ),
          ),
        ),
      ),
    );
  }
}

/// The small square indigo "+" button the web uses for page-level add
/// actions on Watch Now and Library.
class PageAddButton extends StatelessWidget {
  const PageAddButton({super.key, required this.onPressed, this.tooltip});

  final VoidCallback onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return PageIconButton(
      icon: Icons.add,
      tooltip: tooltip ?? 'Add',
      onPressed: onPressed,
      background: palette.accent,
      foreground: palette.onAccent,
      iconSize: 20,
      shadow: true,
    );
  }
}
