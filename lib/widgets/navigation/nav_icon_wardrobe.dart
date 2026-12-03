import 'package:flutter/material.dart';

/// Custom bottom-navbar icon for the center Wardrobe tab:
/// a minimalist architectural double-door atelier wardrobe cabinet with
/// subtle drawer divider, symmetrical pulls, and clean cabinet feet.
class NavIconWardrobe extends StatelessWidget {
  const NavIconWardrobe({
    super.key,
    required this.isActive,
    this.size = 24.0,
    this.inactiveColor = const Color(0xFFF3E6CE),
    this.activeColor = const Color(0xFF16110D),
    this.cutoutColor = const Color(0xFFFED897),
  });

  final bool isActive;
  final double size;
  final Color inactiveColor;
  final Color activeColor;
  final Color cutoutColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeOutCubic,
        transitionBuilder: (child, animation) {
          final scale = Tween<double>(begin: 0.9, end: 1.0).animate(animation);
          return FadeTransition(
            opacity: animation,
            child: ScaleTransition(scale: scale, child: child),
          );
        },
        child: CustomPaint(
          key: ValueKey<bool>(isActive),
          size: Size.square(size),
          painter: _NavWardrobePainter(
            isActive: isActive,
            inactiveColor: inactiveColor,
            activeColor: activeColor,
            cutoutColor: cutoutColor,
          ),
        ),
      ),
    );
  }
}

class _NavWardrobePainter extends CustomPainter {
  const _NavWardrobePainter({
    required this.isActive,
    required this.inactiveColor,
    required this.activeColor,
    required this.cutoutColor,
  });

  final bool isActive;
  final Color inactiveColor;
  final Color activeColor;
  final Color cutoutColor;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;

    final cabinetRect = RRect.fromLTRBR(
      4.2 * s,
      3.0 * s,
      19.8 * s,
      19.4 * s,
      Radius.circular(2.4 * s),
    );

    if (!isActive) {
      final strokePaint = Paint()
        ..color = inactiveColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6 * s
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      // Outer wardrobe cabinet frame
      canvas.drawRRect(cabinetRect, strokePaint);

      // Center vertical door seam (upper section)
      canvas.drawLine(
        Offset(12.0 * s, 3.0 * s),
        Offset(12.0 * s, 15.2 * s),
        strokePaint,
      );

      // Lower drawer horizontal divider
      canvas.drawLine(
        Offset(4.2 * s, 15.2 * s),
        Offset(19.8 * s, 15.2 * s),
        strokePaint,
      );

      // Symmetrical vertical door pulls
      canvas.drawLine(
        Offset(9.8 * s, 8.2 * s),
        Offset(9.8 * s, 11.2 * s),
        strokePaint,
      );
      canvas.drawLine(
        Offset(14.2 * s, 8.2 * s),
        Offset(14.2 * s, 11.2 * s),
        strokePaint,
      );

      // Centered drawer pull
      canvas.drawLine(
        Offset(10.5 * s, 17.3 * s),
        Offset(13.5 * s, 17.3 * s),
        strokePaint,
      );

      // Short subtle cabinet feet
      canvas.drawLine(
        Offset(7.2 * s, 19.4 * s),
        Offset(6.8 * s, 21.1 * s),
        strokePaint,
      );
      canvas.drawLine(
        Offset(16.8 * s, 19.4 * s),
        Offset(17.2 * s, 21.1 * s),
        strokePaint,
      );
      return;
    }

    // Active state: solid cabinet body with crisp cutout seams & pulls
    final fillPaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.fill;

    final footPaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75 * s
      ..strokeCap = StrokeCap.round;

    final cutoutPaint = Paint()
      ..color = cutoutColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * s
      ..strokeCap = StrokeCap.round;

    canvas.drawRRect(cabinetRect, fillPaint);

    // Cabinet feet
    canvas.drawLine(
      Offset(7.2 * s, 19.2 * s),
      Offset(6.8 * s, 21.1 * s),
      footPaint,
    );
    canvas.drawLine(
      Offset(16.8 * s, 19.2 * s),
      Offset(17.2 * s, 21.1 * s),
      footPaint,
    );

    // Negative-space door seam, drawer divider & handles
    canvas.drawLine(
      Offset(12.0 * s, 3.0 * s),
      Offset(12.0 * s, 15.2 * s),
      cutoutPaint,
    );
    canvas.drawLine(
      Offset(4.2 * s, 15.2 * s),
      Offset(19.8 * s, 15.2 * s),
      cutoutPaint,
    );
    canvas.drawLine(
      Offset(9.8 * s, 8.2 * s),
      Offset(9.8 * s, 11.2 * s),
      cutoutPaint,
    );
    canvas.drawLine(
      Offset(14.2 * s, 8.2 * s),
      Offset(14.2 * s, 11.2 * s),
      cutoutPaint,
    );
    canvas.drawLine(
      Offset(10.5 * s, 17.3 * s),
      Offset(13.5 * s, 17.3 * s),
      cutoutPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _NavWardrobePainter oldDelegate) {
    return oldDelegate.isActive != isActive ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.cutoutColor != cutoutColor;
  }
}
