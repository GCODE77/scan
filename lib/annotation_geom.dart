// 주석(손글씨·형광펜·글자 상자)의 좌표 변환과 선 그리기. 순수 Dart 라서 PC 에서 `dart test` 로 시험한다.
//
// 좌표 약속
// * 모든 좌표는 '편 이미지(flat)' 기준 0~1 정규화다. 회전(quarterTurns)은 아직 적용되지 않은 상태.
// * 선 굵기(width)는 편 이미지 너비에 대한 비율이다. 이미지를 잘라도 화면 위 굵기(픽셀)가 그대로이도록 자를 때 다시 계산한다.
// * 글자 상자는 투명 PNG 와 편 이미지 기준 사각형(rect), 그리고 PNG 가 똑바로 서 보이는 페이지 회전 수(turns)로 이루어진다.
import 'dart:math' as math;
import 'dart:typed_data';

import 'store_codec.dart' show Box, Pt;

/// 주석 종류 이름 (doc.json 에 그대로 적힌다)
const String kAnnPen = 'pen';
const String kAnnHighlighter = 'hl';
const String kAnnText = 'txt';

/// 메모리 안의 주석 하나. 선(pen·hl)이거나 글자 상자(txt).
class Annotation {
  Annotation.stroke({required this.kind, required this.color, required this.width, required this.pts})
      : rect = null,
        turns = 0,
        png = null;

  Annotation.text({required Box this.rect, required this.turns, required Uint8List this.png})
      : kind = kAnnText,
        color = 0,
        width = 0,
        pts = const [];

  final String kind;

  /// 0xAARRGGBB (선만)
  final int color;

  /// 편 이미지 너비에 대한 굵기 비율 (선만)
  final double width;
  final List<Pt> pts;

  /// 글자 상자의 편 이미지 기준 사각형 (왼쪽, 위, 너비, 높이)
  final Box? rect;

  /// 글자 상자 PNG 가 똑바로 서 보이는 페이지 회전 수 (90도 단위)
  final int turns;
  final Uint8List? png;

  bool get isText => kind == kAnnText;
}

// ── 회전 (편 이미지 ↔ 보이는 화면) ──

/// 편 이미지의 점 (0~1)이 [turns]번 오른쪽 90도 회전한 화면에서 어디 있는지.
Pt flatToView(Pt p, int turns) => switch (turns % 4) {
      1 => (1 - p.$2, p.$1),
      2 => (1 - p.$1, 1 - p.$2),
      3 => (p.$2, 1 - p.$1),
      _ => p,
    };

/// 화면의 점을 편 이미지의 점으로 ([flatToView]의 반대).
Pt viewToFlat(Pt p, int turns) => switch (turns % 4) {
      1 => (p.$2, 1 - p.$1),
      2 => (1 - p.$1, 1 - p.$2),
      3 => (1 - p.$2, p.$1),
      _ => p,
    };

/// 편 이미지 기준 사각형을 화면 기준 사각형으로.
Box flatRectToView(Box r, int turns) {
  final a = flatToView((r.$1, r.$2), turns), b = flatToView((r.$1 + r.$3, r.$2 + r.$4), turns);
  return (math.min(a.$1, b.$1), math.min(a.$2, b.$2), (a.$1 - b.$1).abs(), (a.$2 - b.$2).abs());
}

/// 화면 기준 사각형을 편 이미지 기준 사각형으로.
Box viewRectToFlat(Box r, int turns) {
  final a = viewToFlat((r.$1, r.$2), turns), b = viewToFlat((r.$1 + r.$3, r.$2 + r.$4), turns);
  return (math.min(a.$1, b.$1), math.min(a.$2, b.$2), (a.$1 - b.$1).abs(), (a.$2 - b.$2).abs());
}

// ── 영역 자르기 ──

/// scanner.dart 의 cropNorm 과 같은 규칙으로 정수 픽셀 상자 (x0, y0, x1, y1)을 구한다.
/// [box] 는 [왼쪽, 위, 오른쪽, 아래] 0~1 비율.
(int, int, int, int) cropBoxPx(int w, int h, List<double> box) {
  final x0 = (box[0] * w).round().clamp(0, w - 1);
  final y0 = (box[1] * h).round().clamp(0, h - 1);
  final x1 = (box[2] * w).round().clamp(x0 + 1, w);
  final y1 = (box[3] * h).round().clamp(y0 + 1, h);
  return (x0, y0, x1, y1);
}

/// 선분(픽셀 좌표)이 사각형 [0,cw]x[0,ch] 를 [pad] 만큼 넓힌 범위와 겹치는지 (Liang-Barsky).
bool _segHits(double x0, double y0, double x1, double y1, double cw, double ch, double pad) {
  final xmin = -pad, ymin = -pad, xmax = cw + pad, ymax = ch + pad;
  var t0 = 0.0, t1 = 1.0;
  final dx = x1 - x0, dy = y1 - y0;
  bool clip(double p, double q) {
    if (p == 0) return q >= 0;
    final r = q / p;
    if (p < 0) {
      if (r > t1) return false;
      if (r > t0) t0 = r;
    } else {
      if (r < t0) return false;
      if (r < t1) t1 = r;
    }
    return true;
  }

  return clip(-dx, x0 - xmin) && clip(dx, xmax - x0) && clip(-dy, y0 - ymin) && clip(dy, ymax - y0);
}

/// 편 이미지(w x h 픽셀)를 [crop] 으로 자른 뒤의 주석. 상자 밖으로 완전히 나가면 null.
Annotation? cropAnnotation(Annotation a, int w, int h, (int, int, int, int) crop) {
  final (x0, y0, x1, y1) = crop;
  final cw = (x1 - x0).toDouble(), ch = (y1 - y0).toDouble();
  if (a.isText) {
    final r = a.rect!;
    final l = r.$1 * w - x0, t = r.$2 * h - y0, rw = r.$3 * w, rh = r.$4 * h;
    if (l >= cw || t >= ch || l + rw <= 0 || t + rh <= 0) return null;
    return Annotation.text(rect: (l / cw, t / ch, rw / cw, rh / ch), turns: a.turns, png: a.png!);
  }
  final px = [for (final p in a.pts) (p.$1 * w - x0, p.$2 * h - y0)];
  final pad = a.width * w / 2;
  var hit = false;
  if (px.length == 1) {
    hit = _segHits(px[0].$1, px[0].$2, px[0].$1, px[0].$2, cw, ch, pad);
  }
  for (var i = 1; i < px.length && !hit; i++) {
    hit = _segHits(px[i - 1].$1, px[i - 1].$2, px[i].$1, px[i].$2, cw, ch, pad);
  }
  if (!hit) return null;
  return Annotation.stroke(
    kind: a.kind,
    color: a.color,
    width: a.width * w / cw,
    pts: [for (final p in px) (p.$1 / cw, p.$2 / ch)],
  );
}

/// 영역 자르기 결과: (남은 주석 새 좌표, 완전히 나가서 지운 개수).
(List<Annotation>, int) cropAnnotations(List<Annotation> list, int w, int h, (int, int, int, int) crop) {
  final kept = <Annotation>[];
  for (final a in list) {
    final c = cropAnnotation(a, w, h, crop);
    if (c != null) kept.add(c);
  }
  return (kept, list.length - kept.length);
}

// ── 기울기 보정 ──

/// 편 이미지(w x h)를 중심(w/2, h/2) 기준 [angle]도 돌린 뒤의 점.
/// OpenCV getRotationMatrix2D(center, angle, 1) + warpAffine(같은 크기)와 같은 변환이다.
Pt rotatePoint(Pt p, double angle, int w, int h) {
  final r = angle * math.pi / 180;
  final c = math.cos(r), s = math.sin(r);
  final cx = w / 2, cy = h / 2;
  final x = p.$1 * w - cx, y = p.$2 * h - cy;
  return ((c * x + s * y + cx) / w, (-s * x + c * y + cy) / h);
}

/// 기울기 보정 뒤의 주석. 선은 점마다 돌리고, 글자 상자는 중심만 옮긴다(상자 자체는 반듯하게 둔다).
List<Annotation> rotateAnnotations(List<Annotation> list, double angle, int w, int h) => [
      for (final a in list)
        if (a.isText)
          () {
            final r = a.rect!;
            final c = rotatePoint((r.$1 + r.$3 / 2, r.$2 + r.$4 / 2), angle, w, h);
            return Annotation.text(rect: (c.$1 - r.$3 / 2, c.$2 - r.$4 / 2, r.$3, r.$4), turns: a.turns, png: a.png!);
          }()
        else
          Annotation.stroke(
              kind: a.kind, color: a.color, width: a.width, pts: [for (final p in a.pts) rotatePoint(p, angle, w, h)]),
    ];

// ── 그리기 ──

/// 선 하나를 [turns] 회전한 화면(pw x ph 픽셀, BGR 바이트)에 그린다.
/// 펜은 불투명, 형광펜은 곱하기(글씨가 비쳐 보임). 끝은 둥글다.
void paintStrokes(Uint8List bgr, int pw, int ph, int turns, List<Annotation> strokes) {
  final flatW = turns % 2 == 0 ? pw : ph; // 굵기 기준: 편 이미지 너비(픽셀)
  for (final a in strokes) {
    if (a.isText || a.pts.isEmpty) continue;
    final pts = [
      for (final p in a.pts)
        () {
          final v = flatToView(p, turns);
          return (v.$1 * pw, v.$2 * ph);
        }()
    ];
    final r = math.max(0.5, a.width * flatW / 2);
    _paintOne(bgr, pw, ph, pts, r, a.color, a.kind == kAnnHighlighter);
  }
}

void _paintOne(Uint8List bgr, int pw, int ph, List<(double, double)> pts, double r, int argb, bool multiply) {
  var minX = pts.first.$1, maxX = minX, minY = pts.first.$2, maxY = minY;
  for (final p in pts) {
    minX = math.min(minX, p.$1);
    maxX = math.max(maxX, p.$1);
    minY = math.min(minY, p.$2);
    maxY = math.max(maxY, p.$2);
  }
  final bx0 = math.max(0, (minX - r - 1).floor()), by0 = math.max(0, (minY - r - 1).floor());
  final bx1 = math.min(pw, (maxX + r + 2).ceil()), by1 = math.min(ph, (maxY + r + 2).ceil());
  if (bx1 <= bx0 || by1 <= by0) return;
  final bw = bx1 - bx0, bh = by1 - by0;
  final cov = Uint8List(bw * bh);

  void seg(double ax, double ay, double bx, double by) {
    final sx0 = math.max(bx0, (math.min(ax, bx) - r - 1).floor()), sx1 = math.min(bx1, (math.max(ax, bx) + r + 2).ceil());
    final sy0 = math.max(by0, (math.min(ay, by) - r - 1).floor()), sy1 = math.min(by1, (math.max(ay, by) + r + 2).ceil());
    final dx = bx - ax, dy = by - ay;
    final len2 = dx * dx + dy * dy;
    for (var y = sy0; y < sy1; y++) {
      final cy = y + 0.5;
      for (var x = sx0; x < sx1; x++) {
        final cx = x + 0.5;
        var t = len2 == 0 ? 0.0 : ((cx - ax) * dx + (cy - ay) * dy) / len2;
        t = t.clamp(0.0, 1.0);
        final ex = cx - (ax + t * dx), ey = cy - (ay + t * dy);
        final d = math.sqrt(ex * ex + ey * ey);
        final c = (r + 0.5 - d).clamp(0.0, 1.0); // 가장자리 1픽셀 부드럽게
        if (c <= 0) continue;
        final v = (c * 255).round();
        final i = (y - by0) * bw + (x - bx0);
        if (v > cov[i]) cov[i] = v;
      }
    }
  }

  if (pts.length == 1) {
    seg(pts[0].$1, pts[0].$2, pts[0].$1, pts[0].$2);
  } else {
    for (var i = 1; i < pts.length; i++) {
      seg(pts[i - 1].$1, pts[i - 1].$2, pts[i].$1, pts[i].$2);
    }
  }

  final cr = (argb >> 16) & 0xFF, cg = (argb >> 8) & 0xFF, cb = argb & 0xFF;
  for (var y = 0; y < bh; y++) {
    for (var x = 0; x < bw; x++) {
      final v = cov[y * bw + x];
      if (v == 0) continue;
      final a = v / 255.0;
      final di = ((y + by0) * pw + (x + bx0)) * 3;
      if (multiply) {
        bgr[di] = (bgr[di] * (1 - a) + bgr[di] * cb / 255 * a).round();
        bgr[di + 1] = (bgr[di + 1] * (1 - a) + bgr[di + 1] * cg / 255 * a).round();
        bgr[di + 2] = (bgr[di + 2] * (1 - a) + bgr[di + 2] * cr / 255 * a).round();
      } else {
        bgr[di] = (bgr[di] * (1 - a) + cb * a).round();
        bgr[di + 1] = (bgr[di + 1] * (1 - a) + cg * a).round();
        bgr[di + 2] = (bgr[di + 2] * (1 - a) + cr * a).round();
      }
    }
  }
}

/// 글자 상자를 [turns] 회전한 화면에 얹기 위한 값: (PNG 를 더 돌릴 90도 수, 화면 기준 사각형).
(int, Box) textPlacement(Annotation a, int turns) => (((turns - a.turns) % 4 + 4) % 4, flatRectToView(a.rect!, turns));
