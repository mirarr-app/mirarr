import 'package:Mirarr/utils/retro_pixel_theme.dart';
import 'package:flutter/material.dart';

class CustomDivider extends StatelessWidget {
  const CustomDivider({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final ext = RetroPixelThemeExtension.maybeOf(context);
    if (ext != null && ext.isRetroPixel) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
        child: SizedBox(
          height: 4,
          width: double.infinity,
          child: CustomPaint(
            painter: _RetroPixelDividerPainter(
              primaryColor: Theme.of(context).colorScheme.primary,
              borderColor: ext.borderColor,
            ),
          ),
        ),
      );
    }

    return const Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 0),
      child: Divider(color: Colors.white60, thickness: 1),
    );
  }
}

class _RetroPixelDividerPainter extends CustomPainter {
  final Color primaryColor;
  final Color borderColor;

  const _RetroPixelDividerPainter({
    required this.primaryColor,
    required this.borderColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;
    const double block = 4.0;
    const double gap = 4.0;
    int index = 0;
    for (double x = 0; x < size.width; x += block + gap) {
      paint.color = index % 4 == 0 ? primaryColor : borderColor;
      final double width = (x + block > size.width) ? size.width - x : block;
      canvas.drawRect(Rect.fromLTWH(x, 0, width, 2), paint);
      index++;
    }
  }

  @override
  bool shouldRepaint(covariant _RetroPixelDividerPainter oldDelegate) {
    return oldDelegate.primaryColor != primaryColor ||
        oldDelegate.borderColor != borderColor;
  }
}
