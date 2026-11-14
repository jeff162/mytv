// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import 'mytv_theme.dart';

/// The web's red error and green success boxes (`bg-red-50 border-red-200`
/// / `bg-green-50 border-green-200`), used in the import panels and Friend
/// Network.
class MessageBox extends StatelessWidget {
  const MessageBox({super.key, required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final color = isError ? palette.danger : palette.success;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isError ? palette.dangerTint : palette.successTint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isError ? palette.dangerBorder : palette.successBorder,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                isError ? Icons.info_outline : Icons.check,
                size: 14,
                color: color,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
