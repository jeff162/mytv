// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import 'mytv_theme.dart';

/// The web's centered dialog card: white, `rounded-3xl`, a zinc-200 border,
/// `shadow-2xl`, `p-6`, at most `max-w-sm` wide.
class WebDialogCard extends StatelessWidget {
  const WebDialogCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 384),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: palette.borderStrong),
            boxShadow: myTvShadow2xl,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The web dialog's Cancel (white, bordered) and confirm (indigo) buttons.
class DialogButton extends StatelessWidget {
  const DialogButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.busy = false,
  });

  final String label;

  /// Null disables the button.
  final VoidCallback? onPressed;
  final bool primary;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return _WebButton(
      label: label,
      onPressed: onPressed,
      primary: primary,
      busy: busy,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    );
  }
}

/// The web's full-width button (`py-4 rounded-2xl font-bold`): white and
/// bordered, or indigo for the page's main action.
class WideButton extends StatelessWidget {
  const WideButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.primary = false,
    this.busy = false,
  });

  final String label;
  final IconData? icon;

  /// Null disables the button.
  final VoidCallback? onPressed;
  final bool primary;

  /// Shows a spinner in place of the icon, as the web's `Loader2` does.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return _WebButton(
      label: label,
      icon: icon,
      onPressed: onPressed,
      primary: primary,
      busy: busy,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      gap: 12,
    );
  }
}

class _WebButton extends StatelessWidget {
  const _WebButton({
    required this.label,
    required this.onPressed,
    required this.primary,
    required this.busy,
    required this.padding,
    this.icon,
    this.gap = 8,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool busy;
  final EdgeInsets padding;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final foreground = primary ? palette.onAccent : palette.textStrong;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: primary ? BorderSide.none : BorderSide(color: palette.borderStrong),
    );
    final icon = this.icon;
    return Opacity(
      opacity: onPressed == null ? 0.5 : 1,
      child: Material(
        color: primary ? palette.accent : palette.surface,
        shape: shape,
        child: InkWell(
          onTap: onPressed,
          customBorder: shape,
          child: Padding(
            padding: padding,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: gap,
              children: [
                if (busy)
                  SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: foreground,
                    ),
                  )
                else if (icon != null)
                  Icon(icon, size: 20, color: foreground),
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A full-screen utility page, laid out like the web's Manage Data and
/// Sources: a white header bar with a back chevron, title, subtitle and
/// optional [trailing] control, then the page's content.
class UtilityPage extends StatelessWidget {
  const UtilityPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(24, 24, 24, 48),
    this.spacing = 32,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;
  final List<Widget> children;

  /// Around the content; the web's Manage Data uses `p-6`, Sources `px-4`.
  final EdgeInsets padding;

  /// Between [children].
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Scaffold(
      backgroundColor: palette.page,
      body: SafeArea(
        child: Column(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(bottom: BorderSide(color: palette.border)),
              ),
              child: SizedBox(
                height: 64,
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: Icon(
                        Icons.chevron_left,
                        size: 28,
                        color: palette.textSecondary,
                      ),
                    ),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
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
                    if (trailing case final trailing?) ...[
                      const SizedBox(width: 16),
                      trailing,
                    ],
                    const SizedBox(width: 16),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: padding,
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0) SizedBox(height: spacing),
                    children[i],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A section of a [UtilityPage]: the web's icon tile and small bold
/// heading, an optional description, then the section's content.
class UtilitySection extends StatelessWidget {
  const UtilitySection({
    super.key,
    required this.icon,
    required this.title,
    required this.children,
    this.description,
    this.iconBackground,
    this.iconColor,
    this.titleColor,
  });

  final IconData icon;
  final String title;
  final String? description;
  final Color? iconBackground;
  final Color? iconColor;

  /// Red for the web's Danger Zone.
  final Color? titleColor;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final description = this.description;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: iconBackground ?? palette.accentTint,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                icon,
                size: 20,
                color: iconColor ?? palette.onAccentTint,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: titleColor ?? palette.textHeading,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (description != null) ...[
          Text(
            description,
            style: TextStyle(
              fontSize: 14,
              height: 1.625,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
        ],
        ...children,
      ],
    );
  }
}

/// A small uppercase label above a form field, as the web's forms have.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: MyTvPalette.of(context).textStrong,
        ),
      ),
    );
  }
}
