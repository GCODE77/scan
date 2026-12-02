import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import 'output_calc.dart';

/// 사진에 얹을 워터마크 글자 그림 (투명 PNG, 이미 비스듬히 돌려져 있다).
class WatermarkPng {
  const WatermarkPng(this.png, this.width, this.height, this.refFont);

  final Uint8List png;
  final int width, height;
  final double refFont;
}

bool _fontLoaded = false;
const _family = 'WmNanumGothic';

Future<void> _ensureFont() async {
  if (_fontLoaded) return;
  final loader = FontLoader(_family)..addFont(rootBundle.load('assets/fonts/NanumGothic-Regular.ttf'));
  await loader.load();
  _fontLoaded = true;
}

TextPainter _painter(String text, double size, int grey, double opacity) => TextPainter(
      text: TextSpan(
          text: text,
          style: TextStyle(
              fontFamily: _family,
              fontSize: size,
              color: Color(grey | 0xFF000000).withValues(alpha: opacity))),
      textDirection: TextDirection.ltr,
    )..layout();

/// 워터마크 글자를 메인 isolate에서 dart:ui 로 그린다 (compute 안에서는 글꼴을 못 쓴다).
/// 글자가 비었거나 그릴 수 없으면 null. [color]·[opacity]·[angle](라디안, 양수는 위로 올라감)은 편집 화면의
/// '워터마크 넣기'가 고르며, 저장 시트는 기본값(회색·0.18·kWmAngle)을 쓴다.
Future<WatermarkPng?> renderWatermarkPng(String text,
    {int color = kWmGrey, double opacity = kWmOpacity, double angle = kWmAngle}) async {
  if (text.trim().isEmpty) return null;
  await _ensureFont();
  final probe = _painter(text, 100, color, opacity);
  final font = watermarkRefFont(probe.width, probe.height, angle: angle);
  final tp = _painter(text, font, color, opacity);
  final (rw, rh) = rotatedBox(tp.width, tp.height, angle);
  final w = rw.ceil() + 2, h = rh.ceil() + 2;
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  // 화면 좌표에서 시계 반대 방향이 위로 올라가는 PDF 워터마크와 같다
  canvas.translate(w / 2, h / 2);
  canvas.rotate(-angle);
  tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  if (data == null) return null;
  return WatermarkPng(data.buffer.asUint8List(), w, h, font);
}
