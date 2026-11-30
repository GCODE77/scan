// 콜라주 JPG 그리기 (OpenCV). 배치 좌표는 layout_calc.dart 의 순수 함수가 정한다.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'layout_calc.dart';

/// isolate에서 실행된다: 페이지 사진 (최대 n장)을 A4 한 장 격자에 놓은 JPG.
/// (JPG 목록, 칸 수 n, A4 긴 변 픽셀(null이면 300dpi), JPG 화질). 빈 칸과 바깥 여백은 흰색.
Future<Uint8List> collageJpg((List<Uint8List>, int, int?, int) args) async {
  final (jpgs, n, maxSide, quality) = args;
  final (cw, ch) = collageCanvasPx(maxSide);
  final sc = ch / kA4H;
  final mats = [for (final j in jpgs) cv.imdecode(j, cv.IMREAD_COLOR)];
  final cells = collageLayout([for (final m in mats) (m.cols, m.rows)], n);
  final buf = Uint8List(cw * ch * 3)..fillRange(0, cw * ch * 3, 255);
  for (var i = 0; i < mats.length; i++) {
    final c = cells[i];
    if (c == null) continue;
    final x0 = math.max(0, math.min(cw - 1, (c.x * sc).round()));
    final y0 = math.max(0, math.min(ch - 1, (c.y * sc).round()));
    final w = math.max(1, math.min(cw - x0, (c.w * sc).round()));
    final h = math.max(1, math.min(ch - y0, (c.h * sc).round()));
    final r = cv.resize(mats[i], (w, h), interpolation: cv.INTER_AREA);
    final d = r.data;
    for (var row = 0; row < h; row++) {
      buf.setRange(((y0 + row) * cw + x0) * 3, ((y0 + row) * cw + x0 + w) * 3, d, row * w * 3);
    }
  }
  final out = cv.Mat.fromList(ch, cw, cv.MatType.CV_8UC3, buf);
  return cv.imencode('.jpg', out, params: cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, quality])).$2;
}
