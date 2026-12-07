// 책상 위에 비스듬히 놓인 책 쪽 사진 (자르기 화면용 가짜 사진).
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'fake_art.dart';

/// 돌려주는 점은 사진 픽셀 좌표의 네 모서리(왼쪽 위부터 시계 방향).
Future<(Uint8List, List<Offset>)> deskPhoto({int w = 1500, int h = 2000}) async {
  final pageBytes = await bookPage(w: 1000, h: 1400);
  final codec = await ui.instantiateImageCodec(pageBytes);
  final page = (await codec.getNextFrame()).image;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(w.toDouble(), h.toDouble()),
            const [Color(0xFF6B4A32), Color(0xFF8A6244), Color(0xFF5E3F2A)], const [0.0, 0.5, 1.0]));
  final grain = Paint()
    ..color = const Color(0x22000000)
    ..strokeWidth = 3;
  for (var y = 20.0; y < h; y += 38) {
    c.drawLine(Offset(0, y), Offset(w.toDouble(), y + 14), grain);
  }
  const ang = -0.07;
  final center = Offset(w / 2 + 10, h / 2 + 20);
  const pw = 1100.0, ph = 1540.0;
  c.save();
  c.translate(center.dx, center.dy);
  c.rotate(ang);
  c.drawRect(
      Rect.fromCenter(center: const Offset(14, 18), width: pw, height: ph),
      Paint()
        ..color = const Color(0x66000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18));
  c.drawImageRect(page, const Rect.fromLTWH(0, 0, 1000, 1400), Rect.fromCenter(center: Offset.zero, width: pw, height: ph),
      Paint()..filterQuality = FilterQuality.medium);
  c.restore();
  final ca = math.cos(ang), sa = math.sin(ang);
  Offset rot(double x, double y) => center + Offset(x * ca - y * sa, x * sa + y * ca);
  final corners = [rot(-pw / 2, -ph / 2), rot(pw / 2, -ph / 2), rot(pw / 2, ph / 2), rot(-pw / 2, ph / 2)];
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return (data!.buffer.asUint8List(), corners);
}
