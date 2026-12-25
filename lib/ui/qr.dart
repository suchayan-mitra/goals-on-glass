import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

class QrPainter extends CustomPainter {
  QrPainter(this.url)
    : qr = QrImage(
        QrCode.fromData(data: url, errorCorrectLevel: QrErrorCorrectLevel.M),
      );
  final String url;
  final QrImage qr;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final unit = size.width / (qr.moduleCount + 8);
    final brush = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (int y = 0; y < qr.moduleCount; y++) {
      for (int x = 0; x < qr.moduleCount; x++) {
        if (qr.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH((x + 4) * unit, (y + 4) * unit, unit, unit),
            brush,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(QrPainter old) => old.url != url;
}
