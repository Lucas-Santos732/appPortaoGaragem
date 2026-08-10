import 'package:flutter/material.dart';

class GarageLogo extends StatelessWidget {
  final double size;
  final Color color;

  const GarageLogo({
    super.key,
    this.size = 24.0,
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _AmericanGaragePainter(color: color),
      ),
    );
  }
}

class _AmericanGaragePainter extends CustomPainter {
  final Color color;

  _AmericanGaragePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.065
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fillPaint = Paint()
      ..color = color.withValues(alpha: 0.12)
      ..style = PaintingStyle.fill;

    // 1. House & Roof Outline
    final path = Path()
      ..moveTo(w * 0.1, h * 0.92)
      ..lineTo(w * 0.1, h * 0.45)
      ..lineTo(w * 0.5, h * 0.12)
      ..lineTo(w * 0.9, h * 0.45)
      ..lineTo(w * 0.9, h * 0.92)
      ..close();

    canvas.drawPath(path, fillPaint);
    canvas.drawPath(path, paint);

    // 2. Attic Vent (Circular Window)
    final atticCenter = Offset(w * 0.5, h * 0.28);
    final atticRadius = w * 0.06;
    canvas.drawCircle(atticCenter, atticRadius, paint);

    // 3. Garage Door Frame
    final doorPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.05
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final left = w * 0.22;
    final right = w * 0.78;
    final top = h * 0.52;
    final bottom = h * 0.92;

    canvas.drawRect(
      Rect.fromLTRB(left, top, right, bottom),
      doorPaint,
    );

    // 4. Center Vertical Division (Swinging Doors Look)
    canvas.drawLine(
      Offset(w * 0.5, top),
      Offset(w * 0.5, bottom),
      doorPaint,
    );

    // 5. Horizontal Divisions
    final doorHeight = bottom - top;
    final panelH = doorHeight / 3;

    canvas.drawLine(
      Offset(left, top + panelH),
      Offset(right, top + panelH),
      doorPaint,
    );
    canvas.drawLine(
      Offset(left, top + 2 * panelH),
      Offset(right, top + 2 * panelH),
      doorPaint,
    );

    // 6. Top Windows Grid
    final winStroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.035
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final winW = (w * 0.5 - left) - w * 0.08;
    final winH = panelH - h * 0.05;

    final leftWin = Rect.fromLTWH(left + w * 0.04, top + h * 0.03, winW, winH);
    final rightWin = Rect.fromLTWH(w * 0.5 + w * 0.04, top + h * 0.03, winW, winH);

    canvas.drawRect(leftWin, winStroke);
    canvas.drawRect(rightWin, winStroke);

    // 7. Small Door Handles in the Middle
    final handlePaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    canvas.drawCircle(Offset(w * 0.44, top + 1.5 * panelH), w * 0.025, handlePaint);
    canvas.drawCircle(Offset(w * 0.56, top + 1.5 * panelH), w * 0.025, handlePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
