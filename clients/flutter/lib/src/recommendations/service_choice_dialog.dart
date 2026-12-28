// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../theme/mytv_theme.dart';
import '../theme/panel_dialog.dart';

/// The web's `ServiceChoiceModal`: asks which source a show will be watched
/// on when Accept finds it on more than one of the profile's sources.
/// [options] are service names, shown as [labelFor] writes them. Returns
/// the pick, or null when the dialog is dismissed, which accepts nothing.
Future<String?> showServiceChoiceDialog(
  BuildContext context, {
  required String title,
  required List<String> options,
  required String Function(String name) labelFor,
}) {
  return showDialog<String>(
    context: context,
    barrierColor: MyTvColors.zinc900.withValues(alpha: 0.4),
    builder: (context) {
      final palette = MyTvPalette.of(context);
      return PanelDialog(
        title: 'Where will you watch it?',
        subtitle: title,
        placement: PanelPlacement.aboveNavigation,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            for (final name in options)
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(name),
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.all(12),
                  side: BorderSide(color: palette.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  labelFor(name),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
