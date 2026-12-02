import 'dart:math' as math;
import 'dart:typed_data';


/// 마스크 격자의 긴 변 최대 픽셀
const int kMaskSide = 1200;

/// 이미지 크기에 대한 마스크 격자 크기
(int, int) maskGrid(int w, int h, {int maxSide = kMaskSide}) {
  final s = math.min(1.0, maxSide / math.max(w, h));
  return (math.max(1, (w * s).round()), math.max(1, (h * s).round()));
}


/// 굵은 선(점들을 이은 선)을 마스크에 칠한다. 좌표·반지름은 격자 픽셀.
void maskStroke(Uint8List m, int gw, int gh, List<(double, double)> pts, double radius) {
  if (pts.isEmpty) return;
  final step = math.max(1.0, radius * 0.5);
  var (px, py) = pts.first;
  _stamp(m, gw, gh, px, py, radius);
  for (var i = 1; i < pts.length; i++) {
    final (x, y) = pts[i];
    final d = math.sqrt((x - px) * (x - px) + (y - py) * (y - py));
    final n = (d / step).ceil();
    for (var k = 1; k <= n; k++) {
      _stamp(m, gw, gh, px + (x - px) * k / n, py + (y - py) * k / n, radius);
    }
    px = x;
    py = y;
  }
}

void _stamp(Uint8List m, int gw, int gh, double cx, double cy, double r) {
  final x0 = math.max(0, (cx - r).floor()), x1 = math.min(gw - 1, (cx + r).ceil());
  final y0 = math.max(0, (cy - r).floor()), y1 = math.min(gh - 1, (cy + r).ceil());
  final r2 = r * r;
  for (var y = y0; y <= y1; y++) {
    final dy = y + 0.5 - cy;
    for (var x = x0; x <= x1; x++) {
      final dx = x + 0.5 - cx;
      if (dx * dx + dy * dy <= r2) m[y * gw + x] = 255;
    }
  }
}

/// 사각형(격자 픽셀, 두 모서리 순서 무관)을 마스크에 칠한다.
void maskRect(Uint8List m, int gw, int gh, double ax, double ay, double bx, double by) {
  final x0 = math.max(0, math.min(ax, bx).floor()), x1 = math.min(gw - 1, math.max(ax, bx).ceil());
  final y0 = math.max(0, math.min(ay, by).floor()), y1 = math.min(gh - 1, math.max(ay, by).ceil());
  for (var y = y0; y <= y1; y++) {
    for (var x = x0; x <= x1; x++) {
      m[y * gw + x] = 255;
    }
  }
}

/// [src] 의 칠해진 곳을 [dst] 에 합친다 (같은 크기).
void maskUnion(Uint8List dst, Uint8List src) {
  for (var i = 0; i < dst.length; i++) {
    if (src[i] != 0) dst[i] = 255;
  }
}

/// 칠한 픽셀 수
int maskCount(Uint8List m) {
  var n = 0;
  for (final v in m) {
    if (v != 0) n++;
  }
  return n;
}

