// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

/// A QR code for [data], dark on white whatever the theme, as readers expect,
/// with the quiet zone drawn in. Encoded as the web app's is
/// (shared/qrCode.ts): medium error correction, a four-module border.
class QrCodeView extends StatelessWidget {
  QrCodeView({super.key, required this.data, this.size = 240})
    : _image = QrImage(
        QrCode(
          payload: QrPayload.fromString(data),
          errorCorrectLevel: QrErrorCorrectLevel.medium,
        ),
      );

  final String data;
  final double size;
  final QrImage _image;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: data,
      image: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: CustomPaint(
          size: Size.square(size),
          painter: _QrCodePainter(_image),
        ),
      ),
    );
  }
}

class _QrCodePainter extends CustomPainter {
  _QrCodePainter(this.image);

  static const _quietZone = 4;

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    final module = size.width / (count + 2 * _quietZone);
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final path = Path();
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (!image.isDark(row, col)) continue;
        path.addRect(
          Rect.fromLTWH(
            (col + _quietZone) * module,
            (row + _quietZone) * module,
            module,
            module,
          ),
        );
      }
    }
    // Without anti-aliasing, so neighbouring modules leave no hairline seams.
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black
        ..isAntiAlias = false,
    );
  }

  @override
  bool shouldRepaint(_QrCodePainter oldDelegate) => oldDelegate.image != image;
}
