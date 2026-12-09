// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import 'mytv_theme.dart';

/// Two or three equal choices in a tray, after the web Sources form's
/// Streaming / OTA switch (`flex gap-2 p-1 bg-zinc-100 rounded-xl`, the
/// chosen one `bg-white shadow-sm text-indigo-600`).
class SegmentedToggle<T> extends StatelessWidget {
  const SegmentedToggle({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;

  /// Each choice's value and label, in order.
  final List<(T, String)> options;

  /// Null shows the choice fixed: the chosen one stays marked and nothing
  /// can be picked.
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: MyTvPalette.of(context).surfaceMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        spacing: 8,
        children: [
          for (final (option, label) in options)
            Expanded(
              child: _Segment(
                label: label,
                selected: value == option,
                onTap: onChanged == null ? null : () => onChanged!(option),
              ),
            ),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Semantics(
      selected: selected,
      button: true,
      enabled: onTap != null,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? palette.segmentSelected : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          boxShadow: selected ? palette.shadowSm : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? palette.accent
                      : onTap == null
                      ? palette.textTertiary
                      : palette.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
