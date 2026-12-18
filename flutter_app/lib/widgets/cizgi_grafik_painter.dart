import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class CizgiGrafikPainter extends CustomPainter {
  final List<double> degerler;
  final Color renk;
  final String birim;

  CizgiGrafikPainter({
    required this.degerler,
    required this.renk,
    required this.birim,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (degerler.length < 2) return;

    final double minVal = degerler.reduce((a, b) => a < b ? a : b) - 3;
    final double maxVal = degerler.reduce((a, b) => a > b ? a : b) + 3;
    final double aralik = (maxVal - minVal) == 0 ? 1 : (maxVal - minVal);

    final Paint cizgiBoya = Paint()
      ..color = renk
      ..strokeWidth = 2.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final Paint alanBoya = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [renk.withOpacity(0.22), renk.withOpacity(0.0)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    final Paint noktaBoya = Paint()
      ..color = renk
      ..style = PaintingStyle.fill;

    final Paint noktaIcBoya = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final Path yol = Path();
    final Path alanYolu = Path();
    final List<Offset> noktalar = [];

    final double adimX = size.width / (degerler.length - 1);

    for (int i = 0; i < degerler.length; i++) {
      final double x = i * adimX;
      final double oran = (degerler[i] - minVal) / aralik;
      final double y = size.height - (oran * size.height);
      noktalar.add(Offset(x, y));

      if (i == 0) {
        yol.moveTo(x, y);
        alanYolu.moveTo(x, size.height);
        alanYolu.lineTo(x, y);
      } else {
        yol.lineTo(x, y);
        alanYolu.lineTo(x, y);
      }
    }

    alanYolu.lineTo(size.width, size.height);
    alanYolu.close();

    canvas.drawPath(alanYolu, alanBoya);
    canvas.drawPath(yol, cizgiBoya);

    for (int i = 0; i < noktalar.length; i++) {
      canvas.drawCircle(noktalar[i], 5.0, noktaBoya);
      canvas.drawCircle(noktalar[i], 2.2, noktaIcBoya);

      final String etiket = birim == "%"
          ? "%${degerler[i].toInt()}"
          : "${degerler[i].toStringAsFixed(1)}°";

      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: etiket,
          style: const TextStyle(
            color: Color(0xFF181D19),
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      double yaziX = noktalar[i].dx - (tp.width / 2);
      if (yaziX < 0) yaziX = 0;
      if (yaziX + tp.width > size.width) yaziX = size.width - tp.width;

      tp.paint(canvas, Offset(yaziX, noktalar[i].dy - 18));
    }
  }

  @override
  bool shouldRepaint(covariant CizgiGrafikPainter oldDelegate) {
    return !listEquals(oldDelegate.degerler, degerler) ||
        oldDelegate.renk != renk ||
        oldDelegate.birim != birim;
  }
}
