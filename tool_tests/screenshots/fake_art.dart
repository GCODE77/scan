// 스토어 스크린샷용 가짜 그림. 전부 지어낸 내용(가상의 책 쪽, 영수증, 명함)이다.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

Future<Uint8List> _finish(ui.PictureRecorder rec, int w, int h) async {
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

void _text(Canvas c, String s, double x, double y, double size,
    {Color color = const Color(0xFF222222), double width = 900, TextAlign align = TextAlign.left, double height = 1.55, FontWeight? weight}) {
  final tp = TextPainter(
    text: TextSpan(text: s, style: TextStyle(fontFamily: 'Roboto', fontSize: size, color: color, height: height, fontWeight: weight)),
    textDirection: TextDirection.ltr,
    textAlign: align,
  )..layout(minWidth: align == TextAlign.left ? 0 : width, maxWidth: width);
  tp.paint(c, Offset(x, y));
}

const _paras = [
  '언덕 너머로 바람이 불어오자 마을 사람들은 하나둘 문을 열고 나와 먼 하늘을 올려다보았다. 구름은 느리게 흘렀고 들판의 풀잎은 한쪽으로 눕듯이 흔들렸다.',
  '홍길동은 낡은 지도를 펼쳐 놓고 오래 생각에 잠겼다. 길은 두 갈래였다. 한쪽은 강을 따라 내려가는 길이었고 다른 쪽은 숲을 가로질러 산마루로 이어졌다.',
  '"서두를 것 없다." 노인이 말했다. "길은 걷는 사람보다 먼저 가는 법이 없지." 그 말을 들은 소년은 괜히 얼굴이 붉어져 고개를 숙였다.',
  '해가 기울 무렵 그들은 작은 주막에 닿았다. 처마 끝에는 등이 하나 걸려 있었고 부엌에서는 구수한 냄새가 흘러나왔다.',
];

/// 가짜 책 쪽 (종이색 바탕, 제목, 본문, 쪽 번호). 기울어진 사진 느낌은 내지 않는다(편 이미지).
Future<Uint8List> bookPage({int w = 1200, int h = 1700, String title = '제3장  바람이 부는 언덕', int no = 47, Color paper = const Color(0xFFFAF6EC)}) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = paper);
  _text(c, title, 120, 130, 54, width: 960, weight: FontWeight.w700, color: const Color(0xFF111111));
  c.drawLine(const Offset(120, 215), Offset(w - 120.0, 215), Paint()..color = const Color(0xFF888888)..strokeWidth = 3);
  var y = 270.0;
  for (var i = 0; i < 10 && y < h - 220; i++) {
    final s = _paras[i % _paras.length];
    _text(c, s, 120, y, 38, width: w - 240.0, height: 1.7);
    y += 38 * 1.7 * 5.2;
  }
  _text(c, '- $no -', 0, h - 130.0, 34, width: w.toDouble(), align: TextAlign.center, color: const Color(0xFF555555));
  return _finish(rec, w, h);
}

/// 가짜 영수증. [scribble]이 true 면 지울 낙서(펜 자국)를 얹는다.
Future<Uint8List> receipt({int w = 900, int h = 1500, bool scribble = false}) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFFFFFFFF));
  _text(c, '가나다 마트', 0, 90, 64, width: w.toDouble(), align: TextAlign.center, weight: FontWeight.w700);
  _text(c, '서울시 가상구 예시로 123\n전화 02-000-0000', 0, 190, 34, width: w.toDouble(), align: TextAlign.center, color: const Color(0xFF444444));
  c.drawLine(const Offset(60, 330), Offset(w - 60.0, 330), Paint()..color = Colors.black54..strokeWidth = 3);
  const items = [('우유 1L', '2,800'), ('식빵', '3,500'), ('계란 10구', '5,900'), ('사과 3입', '7,200'), ('두부', '2,100'), ('생수 2L', '1,500')];
  var y = 370.0;
  for (final (n, p) in items) {
    _text(c, n, 70, y, 40, width: 500);
    _text(c, p, 0, y, 40, width: w - 70.0, align: TextAlign.right);
    y += 80;
  }
  c.drawLine(Offset(60, y + 10), Offset(w - 60.0, y + 10), Paint()..color = Colors.black54..strokeWidth = 3);
  _text(c, '합계', 70, y + 40, 48, width: 400, weight: FontWeight.w700);
  _text(c, '23,000', 0, y + 40, 48, width: w - 70.0, align: TextAlign.right, weight: FontWeight.w700);
  _text(c, '2026-11-20 14:35   카드결제', 0, y + 160, 32, width: w.toDouble(), align: TextAlign.center, color: const Color(0xFF444444));
  _text(c, '감사합니다', 0, y + 230, 38, width: w.toDouble(), align: TextAlign.center);
  if (scribble) {
    final p = Paint()
      ..color = const Color(0xFF1A3FA8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 11
      ..strokeCap = StrokeCap.round;
    final path = Path()..moveTo(120, 360);
    for (var i = 0; i < 8; i++) {
      path.lineTo(i.isEven ? 520 : 150, 360 + 24 + i * 24.0);
    }
    c.drawPath(path, p);
  }
  return _finish(rec, w, h);
}

/// 가짜 명함 (가상의 회사, 홍길동)
Future<Uint8List> namecard({int w = 1000, int h = 600}) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFFF7F9FC));
  c.drawRect(const Rect.fromLTWH(0, 0, 28, 600), Paint()..color = const Color(0xFF2B5FA8));
  _text(c, '한빛테크 주식회사', 80, 50, 40, width: 840, color: const Color(0xFF2B5FA8), weight: FontWeight.w700);
  _text(c, '영업본부 영업1팀', 80, 170, 30, width: 500, color: const Color(0xFF555555));
  _text(c, '홍길동', 80, 215, 66, width: 500, weight: FontWeight.w700);
  _text(c, '과장', 330, 242, 34, width: 200, color: const Color(0xFF555555));
  _text(c, 'M 010-1234-5678\nT 02-000-1234    F 02-000-1235\nE gildong@example.com', 80, 340, 30, width: 840, height: 1.5);
  _text(c, '서울특별시 가상구 예시로 123, 5층', 80, 505, 28, width: 840, color: const Color(0xFF555555));
  return _finish(rec, w, h);
}

/// 명함을 세로 바탕 위에 올린 보관함 썸네일용 그림
Future<Uint8List> namecardThumb({int w = 1000, int h = 1250}) async {
  final cardBytes = await namecard();
  final codec = await ui.instantiateImageCodec(cardBytes);
  final card = (await codec.getNextFrame()).image;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFFE4E8EE));
  final dst = Rect.fromCenter(center: Offset(w / 2, h / 2), width: 900, height: 540);
  c.drawRect(dst.shift(const Offset(8, 12)), Paint()..color = const Color(0x55000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14));
  c.drawImageRect(card, const Rect.fromLTWH(0, 0, 1000, 600), dst, Paint()..filterQuality = FilterQuality.medium);
  return _finish(rec, w, h);
}
