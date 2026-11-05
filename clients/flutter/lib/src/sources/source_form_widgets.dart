// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../theme/mytv_theme.dart';

/// The web source form's field: `bg-zinc-50 border-zinc-100 rounded-xl`.
InputDecoration sourceFieldDecoration({String? hint}) {
  return myTvInputDecoration(
    hint: hint,
    borderColor: MyTvColors.zinc100,
    fillColor: MyTvColors.zinc50,
  );
}

const sourceFieldText = TextStyle(fontSize: 16, color: MyTvColors.zinc900);

/// The web source form's small grey label above a field.
class SourceFieldLabel extends StatelessWidget {
  const SourceFieldLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        label.toUpperCase(),
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: MyTvColors.zinc400,
        ),
      ),
    );
  }
}

/// The web's Streaming / OTA-Local switch.
class SourceTypeToggle extends StatelessWidget {
  const SourceTypeToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });

  /// `streaming` or `ota`.
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: MyTvColors.zinc100,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        spacing: 8,
        children: [
          for (final (type, label) in const [
            ('streaming', 'Streaming'),
            ('ota', 'OTA / Local'),
          ])
            Expanded(
              child: _Segment(
                label: label,
                selected: value == type,
                onTap: () => onChanged(type),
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
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          boxShadow: selected ? myTvShadowSm : null,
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
                  color: selected ? MyTvColors.indigo600 : MyTvColors.zinc500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
