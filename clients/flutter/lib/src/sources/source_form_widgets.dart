// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../theme/mytv_theme.dart';
import '../theme/segmented_toggle.dart';

/// The web source form's field: `bg-zinc-50 border-zinc-100 rounded-xl`.
InputDecoration sourceFieldDecoration(BuildContext context, {String? hint}) {
  return myTvInputDecoration(context, hint: hint, inset: true);
}

TextStyle sourceFieldText(BuildContext context) =>
    TextStyle(fontSize: 16, color: MyTvPalette.of(context).text);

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
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: MyTvPalette.of(context).textTertiary,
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
    return SegmentedToggle<String>(
      value: value,
      options: const [('streaming', 'Streaming'), ('ota', 'OTA / Local')],
      onChanged: onChanged,
    );
  }
}
