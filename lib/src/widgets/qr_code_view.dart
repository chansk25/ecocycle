import 'motion.dart';
import 'package:flutter/material.dart';

import '../services/handover_qr.dart';

/// A scannable QR symbol drawn from [data], with the quiet zone scanners
/// need around it.
class QrCodeView extends StatelessWidget {
  const QrCodeView({super.key, required this.data, this.size = 220});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) => ValueReveal(
    key: ValueKey(data),
    child: Container(
      width: size,
      height: size,
      color: Colors.white,
      padding: EdgeInsets.all(size * 0.06),
      child: CustomPaint(painter: _QrModulesPainter(qrModules(data))),
    ),
  );
}

class _QrModulesPainter extends CustomPainter {
  _QrModulesPainter(this.modules);

  final List<List<bool>> modules;

  @override
  void paint(Canvas canvas, Size size) {
    final count = modules.length;
    final cell = size.shortestSide / count;
    final paint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var y = 0; y < count; y++) {
      for (var x = 0; x < count; x++) {
        if (modules[y][x]) {
          // Slight overlap avoids hairline gaps between modules.
          canvas.drawRect(
            Rect.fromLTWH(x * cell, y * cell, cell + 0.5, cell + 0.5),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrModulesPainter oldDelegate) =>
      oldDelegate.modules != modules;
}
