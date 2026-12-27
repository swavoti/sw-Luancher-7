import 'package:flutter/material.dart';

enum OemSvgIconKind {
  homeSettings,
  oemStyle,
  appearance,
  wallpaper,
  editIcons,
  homeScreen,
  search,
  appDrawer,
  gestures,
  security,
  performance,
  defaultHome,
  about,
}

class OemSvgIcon extends StatelessWidget {
  final OemSvgIconKind kind;
  final double size;

  const OemSvgIcon({super.key, required this.kind, this.size = 38});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _OemSvgPainter(kind)),
    );
  }
}

class OemHeaderTitle extends StatelessWidget {
  final String title;
  final OemSvgIconKind icon;
  final TextStyle? style;

  const OemHeaderTitle({
    super.key,
    required this.title,
    required this.icon,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OemSvgIcon(kind: icon, size: 28),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            title,
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _OemSvgPainter extends CustomPainter {
  final OemSvgIconKind kind;
  const _OemSvgPainter(this.kind);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 64.0;
    final outer = RRect.fromRectAndRadius(
      Rect.fromLTWH(4 * s, 4 * s, 56 * s, 56 * s),
      Radius.circular(17 * s),
    );
    final white = Paint()..color = Colors.white.withValues(alpha: 0.94);

    void drawBg(List<Color> colors) {
      canvas.drawRRect(
        outer,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ).createShader(outer.outerRect),
      );
    }

    switch (kind) {
      case OemSvgIconKind.homeSettings:
        drawBg(const [Color(0xFF42A5F5), Color(0xFF1E88E5)]);
        canvas.drawCircle(Offset(32 * s, 32 * s), 15 * s, white);
        canvas.drawCircle(
          Offset(32 * s, 32 * s),
          7 * s,
          Paint()..color = const Color(0xFF8E24AA),
        );
      case OemSvgIconKind.oemStyle:
        drawBg(const [Color(0xFF9575CD), Color(0xFF5E35B1)]);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(14 * s, 14 * s, 22 * s, 28 * s),
            Radius.circular(6 * s),
          ),
          Paint()..color = const Color(0xFFFFD54F),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(28 * s, 22 * s, 22 * s, 28 * s),
            Radius.circular(6 * s),
          ),
          Paint()..color = const Color(0xFF4FC3F7),
        );
      case OemSvgIconKind.appearance:
        drawBg(const [Color(0xFFF06292), Color(0xFFD81B60)]);
        canvas.drawCircle(
          Offset(23 * s, 23 * s),
          7 * s,
          Paint()..color = const Color(0xFFFFD54F),
        );
        canvas.drawCircle(
          Offset(41 * s, 23 * s),
          7 * s,
          Paint()..color = const Color(0xFF4FC3F7),
        );
        canvas.drawCircle(
          Offset(23 * s, 41 * s),
          7 * s,
          Paint()..color = const Color(0xFF69F0AE),
        );
        canvas.drawCircle(Offset(41 * s, 41 * s), 7 * s, white);
      case OemSvgIconKind.wallpaper:
        canvas.save();
        canvas.clipRRect(outer);
        drawBg(const [Color(0xFF5C6BC0), Color(0xFF42A5F5), Color(0xFF80DEEA)]);
        canvas.drawCircle(
          Offset(44 * s, 20 * s),
          7 * s,
          Paint()..color = const Color(0xFFFFD54F),
        );
        final m2 = Path()
          ..moveTo(4 * s, 46 * s)
          ..lineTo(24 * s, 26 * s)
          ..lineTo(42 * s, 46 * s)
          ..lineTo(60 * s, 32 * s)
          ..lineTo(60 * s, 60 * s)
          ..lineTo(4 * s, 60 * s)
          ..close();
        canvas.drawPath(
          m2,
          Paint()..color = const Color(0xFF5E35B1),
        );
        final m1 = Path()
          ..moveTo(4 * s, 48 * s)
          ..lineTo(22 * s, 31 * s)
          ..lineTo(38 * s, 60 * s)
          ..lineTo(4 * s, 60 * s)
          ..close();
        canvas.drawPath(
          m1,
          Paint()..color = const Color(0xFFFF7043),
        );
        canvas.restore();
      case OemSvgIconKind.editIcons:
        drawBg(const [Color(0xFF26C6DA), Color(0xFF00838F)]);
        void tile(Rect r, Color c) => canvas.drawRRect(
          RRect.fromRectAndRadius(r, Radius.circular(6 * s)),
          Paint()..color = c,
        );
        tile(
          Rect.fromLTWH(13 * s, 13 * s, 16 * s, 16 * s),
          const Color(0xFFFFD54F),
        );
        tile(
          Rect.fromLTWH(35 * s, 13 * s, 16 * s, 16 * s),
          const Color(0xFFFF8A65),
        );
        tile(
          Rect.fromLTWH(13 * s, 35 * s, 16 * s, 16 * s),
          const Color(0xFF69F0AE),
        );
        tile(
          Rect.fromLTWH(35 * s, 35 * s, 16 * s, 16 * s),
          Colors.white,
        );
      case OemSvgIconKind.homeScreen:
        drawBg(const [Color(0xFF4DB6AC), Color(0xFF00796B)]);
        final house = Path()
          ..moveTo(16 * s, 32 * s)
          ..lineTo(32 * s, 17 * s)
          ..lineTo(48 * s, 32 * s)
          ..lineTo(48 * s, 48 * s)
          ..lineTo(36 * s, 48 * s)
          ..lineTo(36 * s, 37 * s)
          ..lineTo(28 * s, 37 * s)
          ..lineTo(28 * s, 48 * s)
          ..lineTo(16 * s, 48 * s)
          ..close();
        canvas.drawPath(house, white);
      case OemSvgIconKind.search:
        drawBg(const [Color(0xFF4FC3F7), Color(0xFF0288D1)]);
        canvas.drawCircle(
          Offset(28 * s, 28 * s),
          11 * s,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5 * s,
        );
        canvas.drawLine(
          Offset(37 * s, 37 * s),
          Offset(47 * s, 47 * s),
          Paint()
            ..color = const Color(0xFFFFD54F)
            ..strokeWidth = 5.5 * s
            ..strokeCap = StrokeCap.round,
        );
      case OemSvgIconKind.appDrawer:
        drawBg(const [Color(0xFF7986CB), Color(0xFF3949AB)]);
        final dots = [
          const Color(0xFFFFD54F),
          Colors.white,
          const Color(0xFF69F0AE),
          const Color(0xFFFF8A65),
          Colors.white,
          const Color(0xFF4FC3F7),
          Colors.white,
          const Color(0xFFCE93D8),
          Colors.white,
        ];
        var idx = 0;
        for (var r = 0; r < 3; r++) {
          for (var c = 0; c < 3; c++) {
            canvas.drawCircle(
              Offset((20 + c * 12) * s, (20 + r * 12) * s),
              4.2 * s,
              Paint()..color = dots[idx++],
            );
          }
        }
      case OemSvgIconKind.gestures:
        drawBg(const [Color(0xFFFF8A65), Color(0xFFE64A19)]);
        final wave = Path()
          ..moveTo(17 * s, 41 * s)
          ..quadraticBezierTo(32 * s, 17 * s, 47 * s, 34 * s);
        canvas.drawPath(
          wave,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5 * s
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(
          Offset(47 * s, 34 * s),
          5 * s,
          Paint()..color = const Color(0xFFFFD54F),
        );
      case OemSvgIconKind.security:
        drawBg(const [Color(0xFF66BB6A), Color(0xFF2E7D32)]);
        final shield = Path()
          ..moveTo(32 * s, 15 * s)
          ..lineTo(46 * s, 21 * s)
          ..lineTo(46 * s, 33 * s)
          ..cubicTo(46 * s, 42 * s, 39 * s, 48 * s, 32 * s, 51 * s)
          ..cubicTo(25 * s, 48 * s, 18 * s, 42 * s, 18 * s, 33 * s)
          ..lineTo(18 * s, 21 * s)
          ..close();
        canvas.drawPath(shield, white);
        canvas.drawCircle(
          Offset(32 * s, 33 * s),
          5 * s,
          Paint()..color = const Color(0xFF2E7D32),
        );
      case OemSvgIconKind.performance:
        drawBg(const [Color(0xFFFFB74D), Color(0xFFEF6C00)]);
        final bolt = Path()
          ..moveTo(35 * s, 14 * s)
          ..lineTo(20 * s, 34 * s)
          ..lineTo(31 * s, 34 * s)
          ..lineTo(29 * s, 50 * s)
          ..lineTo(44 * s, 30 * s)
          ..lineTo(33 * s, 30 * s)
          ..close();
        canvas.drawPath(bolt, white);
      case OemSvgIconKind.defaultHome:
        drawBg(const [Color(0xFF26A69A), Color(0xFF00695C)]);
        canvas.drawCircle(
          Offset(32 * s, 32 * s),
          14 * s,
          Paint()..color = const Color(0xFFFFD54F),
        );
        canvas.drawCircle(
          Offset(32 * s, 32 * s),
          6 * s,
          white,
        );
      case OemSvgIconKind.about:
        drawBg(const [Color(0xFF26C6DA), Color(0xFF0097A7)]);
        canvas.drawCircle(Offset(32 * s, 21 * s), 4 * s, white);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(29 * s, 29 * s, 6 * s, 17 * s),
            Radius.circular(3 * s),
          ),
          white,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _OemSvgPainter oldDelegate) =>
      oldDelegate.kind != kind;
}
