import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'annotation_geom.dart';
import 'edit_calc.dart';

/// 페이지 윤곽. 위·아래 가장자리를 각각 조절점 5개(왼쪽 끝 → 오른쪽 끝)로 표현한다.
/// 양면(spread) 모드에서는 가운데 점(인덱스 [kMid])이 책 가운데 접히는 선(제본선)이다.
/// 가장자리 하나의 조절점 수 (양 끝 모서리 포함)
const kPts = 7;
const kMid = kPts ~/ 2;

class PageShape {
  PageShape(this.top, this.bottom, this.spread, {this.leftBow = Offset.zero, this.rightBow = Offset.zero});

  final List<Offset> top;
  final List<Offset> bottom;
  final bool spread;

  /// 왼쪽·오른쪽 변의 가운데가 곧은 선에서 벗어난 정도 (변은 위아래 모서리를 잇는 포물선으로 휜다)
  final Offset leftBow;
  final Offset rightBow;

  PageShape copy({bool? spread}) =>
      PageShape([...top], [...bottom], spread ?? this.spread, leftBow: leftBow, rightBow: rightBow);

  /// 휜 왼쪽/오른쪽 변 위의 점들 (위 모서리 → 아래 모서리)
  List<Offset> sideCurve({required bool left, int n = 24}) {
    final a = left ? top.first : top.last, b = left ? bottom.first : bottom.last;
    final bow = left ? leftBow : rightBow;
    return [
      for (var i = 0; i <= n; i++) Offset.lerp(a, b, i / n)! + bow * (4 * (i / n) * (1 - i / n)),
    ];
  }

  /// 네 변을 따라 닫힌 윤곽선 (위 → 오른쪽 → 아래 → 왼쪽)
  List<Offset> outline() {
    final r = sideCurve(left: false), l = sideCurve(left: true);
    return [...sampleCurve(top), ...r.skip(1), ...sampleCurve(bottom).reversed, ...l.reversed.skip(1)];
  }

  /// 네 모서리만으로 만든 곧은 사각형
  factory PageShape.quad(List<Offset> c, bool spread) => PageShape(
        [for (var i = 0; i < kPts; i++) Offset.lerp(c[0], c[1], i / (kPts - 1))!],
        [for (var i = 0; i < kPts; i++) Offset.lerp(c[3], c[2], i / (kPts - 1))!],
        spread,
      );
}

/// 촬영 사진을 읽고 페이지 윤곽을 찾은 결과.
class Detection {
  Detection(Uint8List jpg, this.width, this.height, this.shape, this.found) : _mem = jpg;

  /// 보관함에서 불러온 것: 원본 사진은 필요할 때만 파일에서 읽는다 (메모리 절약)
  Detection.stored(String this.path, this.width, this.height, this.shape) : found = true;

  Uint8List? _mem;

  /// 보관함에 저장된 원본 사진 경로 (저장 전이면 null)
  String? path;

  /// EXIF 회전이 적용된 원본 (화면 표시와 보정에 공통 사용)
  Uint8List get jpg => _mem ?? File(path!).readAsBytesSync();

  /// 파일로 저장한 뒤에는 메모리에서 내린다
  void storedAt(String p) {
    path = p;
    _mem = null;
  }

  final int width;
  final int height;
  final PageShape shape;

  /// 실제로 페이지 윤곽을 찾았는지 (못 찾으면 기본 사각형)
  final bool found;
}

/// 필터 (색 처리 방식). 기본은 원본.
enum ScanMode { original, bright, magic, shadow, gray, grayscale, bw, invert }

const scanModeLabels = {
  ScanMode.original: '원본',
  ScanMode.bright: '밝게하기',
  ScanMode.magic: '매직 컬러',
  ScanMode.shadow: '음영 제거',
  ScanMode.gray: '흑백',
  ScanMode.grayscale: '그레이스케일',
  ScanMode.bw: '스캔 B/W',
  ScanMode.invert: '반전',
};

// ───────────────────────── 검출 ─────────────────────────

/// isolate에서 실행된다: 사진 경로 → 페이지 윤곽(모서리 + 굴곡) 검출.
/// 곡선이 양 끝을 잇는 직선에서 가장 멀리 벗어난 정도 (직선 길이 대비)
double _bend(List<Offset> pts) {
  final a = pts.first, b = pts.last, d = b - a, len = d.distance;
  if (len == 0) return 0;
  var m = 0.0;
  for (final p in pts) {
    m = math.max(m, ((p - a).dx * d.dy - (p - a).dy * d.dx).abs() / len);
  }
  return m / len;
}

/// 고해상도(긴 변 1600) 밝기 경사. 모서리 정밀 보정용.
class _Grad {
  _Grad(cv.Mat img, double s800) {
    s = 1600 / math.max(img.cols, img.rows);
    f = s / s800;
    final big = cv.resize(img, ((img.cols * s).round(), (img.rows * s).round()), interpolation: cv.INTER_AREA);
    final g = cv.gaussianBlur(cv.cvtColor(big, cv.COLOR_BGR2GRAY), (5, 5), 0);
    w = g.cols;
    h = g.rows;
    gx = Uint8List.fromList(cv.sobel(g, cv.MatType.CV_32F, 1, 0).data).buffer.asFloat32List();
    gy = Uint8List.fromList(cv.sobel(g, cv.MatType.CV_32F, 0, 1).data).buffer.asFloat32List();
    _big = big;
    _gray = g;
  }

  late final cv.Mat _gray;

  /// 테두리 선 (L자 모서리 찾기용), 처음 쓸 때 계산
  late final cv.Mat edges = cv.canny(_gray, 40, 120);

  late final cv.Mat _big;

  /// 흰 종이다운 정도 (밝기 − 3×채도), 처음 쓸 때 계산
  late final Uint8List white = () {
    final lab = Uint8List.fromList(cv.cvtColor(_big, cv.COLOR_BGR2Lab).data);
    final n = w * h, out = Uint8List(n);
    for (var i = 0; i < n; i++) {
      final a = lab[i * 3 + 1] - 128.0, b = lab[i * 3 + 2] - 128.0;
      out[i] = (lab[i * 3] - 3 * math.sqrt(a * a + b * b)).clamp(0, 255).round();
    }
    return Uint8List.fromList(
        cv.gaussianBlur(cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, out), (5, 5), 0).data);
  }();

  /// 흐리게 한 Lab 색 (색 종이 자석용), 처음 쓸 때 계산
  late final Uint8List lab =
      Uint8List.fromList(cv.gaussianBlur(cv.cvtColor(_big, cv.COLOR_BGR2Lab), (5, 5), 0).data);

  /// 종이 색과의 거리 (밝기는 그림자 때문에 절반만 반영). 사진 밖은 아주 멀게.
  double distAt(Offset p, List<double> c) {
    final x = p.dx.round(), y = p.dy.round();
    if (x < 0 || y < 0 || x >= w || y >= h) return 255;
    final i = (y * w + x) * 3;
    final dl = (lab[i] - c[0]) * 0.5, da = lab[i + 1] - c[1], db = lab[i + 2] - c[2];
    return math.sqrt(dl * dl + da * da + db * db);
  }

  double whiteAt(Offset p) {
    final x = p.dx.round(), y = p.dy.round();
    return (x < 0 || y < 0 || x >= w || y >= h) ? 0 : white[y * w + x].toDouble();
  }

  late final double s, f; // f = 800 좌표 → 1600 좌표 배율
  late final int w, h;
  late final Float32List gx, gy;
}

/// 사각형의 네 변을 각각 '안쪽이 밝아지는' 가장 센 경계에 직선으로 맞추고, 교점을 새 모서리로.
/// 많이 움직이면(오검출) 원래 모서리를 둔다.
List<Offset> _refineQuad(_Grad g, List<Offset> q800) {
  final q = [for (final p in q800) p * g.f];
  final c = q.reduce((a, b) => a + b) / 4;
  final lines = <(Offset, Offset)?>[];
  for (var i = 0; i < 4; i++) {
    final a = q[i], b = q[(i + 1) % 4];
    final d = b - a, len = d.distance;
    final t = d / len;
    var n = Offset(-t.dy, t.dx);
    final mid = (a + b) / 2;
    if ((c - mid).dx * n.dx + (c - mid).dy * n.dy < 0) n = -n;
    final band = math.max(6, (len * 0.04).round());
    final pts = <Offset>[];
    for (var k = 0; k < 40; k++) {
      final p = a + d * (0.08 + 0.84 * k / 39);
      Offset? best;
      var bv = 40.0;
      for (var j = -band; j <= band; j++) {
        final x = (p.dx + n.dx * j).round(), y = (p.dy + n.dy * j).round();
        if (x < 1 || y < 1 || x >= g.w - 1 || y >= g.h - 1) continue;
        final v = g.gx[y * g.w + x] * n.dx + g.gy[y * g.w + x] * n.dy;
        if (v > bv) {
          bv = v;
          best = Offset(x.toDouble(), y.toDouble());
        }
      }
      if (best != null) pts.add(best);
    }
    lines.add(pts.length < 10 ? null : _fitLine(pts));
  }
  final diag = (q[2] - q[0]).distance;
  final out = <Offset>[];
  for (var i = 0; i < 4; i++) {
    final l1 = lines[(i + 3) % 4], l2 = lines[i];
    final p = (l1 == null || l2 == null) ? null : _intersect(l1, l2);
    out.add(p != null && (p - q[i]).distance < 0.06 * diag ? p / g.f : q800[i]);
  }
  return out;
}

/// 점들에 직선 맞춤 (주성분 방향, 튀는 점은 두 번 걸러냄) → (지나는 점, 방향)
(Offset, Offset) _fitLine(List<Offset> pts) {
  var p = pts;
  late Offset m, dir;
  for (var it = 0; it < 3; it++) {
    m = p.reduce((a, b) => a + b) / p.length.toDouble();
    var sxx = 0.0, sxy = 0.0, syy = 0.0;
    for (final q in p) {
      final d = q - m;
      sxx += d.dx * d.dx;
      sxy += d.dx * d.dy;
      syy += d.dy * d.dy;
    }
    final ang = 0.5 * math.atan2(2 * sxy, sxx - syy);
    dir = Offset(math.cos(ang), math.sin(ang));
    if (it == 2) break;
    double dist(Offset q) => ((q - m).dx * dir.dy - (q - m).dy * dir.dx).abs();
    final ds = p.map(dist).toList()..sort();
    final lim = math.max(2.0, ds[ds.length ~/ 2] * 3);
    final kept = p.where((q) => dist(q) < lim).toList();
    if (kept.length < 8) break;
    p = kept;
  }
  return (m, dir);
}

Offset? _intersect((Offset, Offset) l1, (Offset, Offset) l2) {
  final (p, r) = l1;
  final (q, s) = l2;
  final den = r.dx * s.dy - r.dy * s.dx;
  if (den.abs() < 1e-6) return null;
  final t = ((q.dx - p.dx) * s.dy - (q.dy - p.dy) * s.dx) / den;
  return p + r * t;
}

/// 사진 한 장 → 페이지 윤곽들. 사진 속에 문서가 여러 장이면 각각 하나씩 (읽는 순서).
Future<List<Detection>> detectPages(String path) async {
  var img = cv.imread(path, flags: cv.IMREAD_COLOR);
  if (img.isEmpty) throw Exception('읽을 수 없는 사진 형식입니다');
  // 글자가 세로로 누워 있으면(문서를 옆으로 찍음) 90도 돌려서 바로 세운다
  if (_orientScore(cv.rotate(img, cv.ROTATE_90_CLOCKWISE)) > _orientScore(img) * 1.3) {
    img = cv.rotate(img, cv.ROTATE_90_CLOCKWISE);
  }
  final w = img.cols, h = img.rows;
  final (_, jpg) = cv.imencode('.jpg', img, params: cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 95]));

  // 작게 줄여서 분석 (속도와 잡음 감소)
  final scale = 800 / math.max(w, h);
  final small = cv.resize(img, ((w * scale).round(), (h * scale).round()), interpolation: cv.INTER_AREA);
  final gray = cv.cvtColor(small, cv.COLOR_BGR2GRAY);
  final blur = cv.gaussianBlur(gray, (7, 7), 0);
  final inkAll = cv.adaptiveThreshold(gray, 255, cv.ADAPTIVE_THRESH_MEAN_C, cv.THRESH_BINARY_INV, 25, 15);

  Offset up(Offset p) => Offset((p.dx / scale).clamp(-w * .1, w * 1.1), (p.dy / scale).clamp(-h * .1, h * 1.1));
  Detection toDet(PageShape s) =>
      Detection(jpg, w, h, PageShape(s.top.map(up).toList(), s.bottom.map(up).toList(), s.spread), true);

  // 흰 종이(판)를 모두 찾는다. 2장 이상이면 각각 한 페이지 (책 제본선 찾기는 하지 않음)
  final papers = _findPapers(small);
  // 평평한 문서의 네 변은 고해상도 밝기 경계에 맞춰 다시 그린다 (모서리 정밀 보정)
  _Grad? grad;
  List<Offset> refine(List<Offset> q) => _refineQuad(grad ??= _Grad(img, scale), q);
  if (papers.length >= 2) {
    return [
      for (final (mask, quad) in papers) toDet(_shapeFor(blur, inkAll, mask, refine(quad), findSpine: false)),
    ];
  }

  var paper = papers.isNotEmpty ? papers.first : _paperMask(blur);
  // 사진 안에 통째로 들어온 종이 한 장도 정밀 보정 (가장자리가 사진 밖이거나 휜 책은 제외)
  if (papers.isNotEmpty) {
    final (mask, quad) = paper!;
    final inside = quad.every((p) => p.dx > 3 && p.dy > 3 && p.dx < small.cols - 4 && p.dy < small.rows - 4);
    if (inside && _findSpine(_Gray(blur), _Gray(inkAll), quad[0], quad[1], quad[2], quad[3]) == null) {
      paper = (mask, refine(quad));
    }
  }
  if (paper == null) {
    // 못 찾으면 사진 전체를 페이지로 (사용자가 원하면 나중에 자르기로 조정)
    final c = [Offset.zero, Offset(w - 1.0, 0), Offset(w - 1.0, h - 1.0), Offset(0, h - 1.0)];
    return [Detection(jpg, w, h, PageShape.quad(c, false), false)];
  }
  return [toDet(_shapeFor(blur, inkAll, paper.$1, paper.$2, findSpine: true))];
}

/// 종이 한 장의 윤곽 (작은 이미지 좌표). [findSpine]이면 제본선·잘린 옆 페이지까지 처리.
PageShape _shapeFor(cv.Mat blur, cv.Mat inkAll, cv.Mat blob, List<Offset> quad0, {required bool findSpine}) {
  // 잉크 (글자·음표·선): 이 종이 안만
  var inkM = cv.bitwiseAND(inkAll, blob);
  inkM = cv.morphologyEx(inkM, cv.MORPH_OPEN, cv.getStructuringElement(cv.MORPH_RECT, (2, 2)));

  final g = _Gray(blur), ink = _Gray(inkM), m = _Gray(blob);
  var [tl, tr, br, bl] = quad0;

  // 1) 제본선: 어두운 골짜기 → 없으면 글자 덩어리 사이 여백
  final shadowSpine = findSpine ? _findSpine(g, ink, tl, tr, br, bl) : null;
  final byShadow = shadowSpine != null;
  final spine = findSpine ? (shadowSpine ?? _inkGapSpine(ink, tl, tr, br, bl)) : null;

  // 2) 사진 밖으로 잘린 옆 페이지는 버린다. 양쪽이 비슷하면 양면.
  var spread = false;
  if (spine != null) {
    final (st, sb) = spine;
    final wl = ((st - tl).distance + (sb - bl).distance) / 2;
    final wr = ((tr - st).distance + (br - sb).distance) / 2;
    if (wl < wr * 0.6) {
      tl = st;
      bl = sb;
    } else if (wr < wl * 0.6) {
      tr = st;
      br = sb;
    } else if (byShadow) {
      // 양면은 제본선 그림자가 보일 때만 (2단 문서의 단 사이 여백은 양면이 아니다)
      spread = true;
    }
  }

  // 3) 굴곡: 페이지 안 글자 줄의 휜 모양 (없으면 종이 가장자리를 따라감)
  final lines = _TextLines(inkM);
  (List<Offset>, List<Offset>) straight(Offset tl, Offset tr, Offset br, Offset bl, int n) => (
        [for (var i = 0; i < n; i++) Offset.lerp(tl, tr, i / (n - 1))!],
        [for (var i = 0; i < n; i++) Offset.lerp(bl, br, i / (n - 1))!],
      );
  (List<Offset>, List<Offset>) curves(Offset tl, Offset tr, Offset br, Offset bl, int n) {
    final byText = lines.edges(tl, tr, br, bl, n);
    if (byText != null) {
      // 거의 안 휘었으면 평평한 종이: 정확한 네 모서리로 반듯하게 (글자 줄 위치보다 모서리가 더 정확)
      if (_bend(byText.$1) < 0.015 && _bend(byText.$2) < 0.015) return straight(tl, tr, br, bl, n);
      return byText;
    }
    // 글자 줄이 없을 때 가장자리를 따라 휘게 만드는 것은 책일 때만 (평평한 종이는 액자·그림자에 속기 쉽다)
    if (spine == null) return straight(tl, tr, br, bl, n);
    final center = (tl + tr + br + bl) / 4;
    final pageH = ((bl - tl).distance + (br - tr).distance) / 2;
    return (
      _traceEdge(m, [for (var i = 0; i < n; i++) Offset.lerp(tl, tr, i / (n - 1))!], center, pageH),
      _traceEdge(m, [for (var i = 0; i < n; i++) Offset.lerp(bl, br, i / (n - 1))!], center, pageH),
    );
  }

  if (spread) {
    final (st, sb) = spine!;
    final (lt, lb) = curves(tl, st, sb, bl, kMid + 1);
    final (rt, rb) = curves(st, tr, br, sb, kMid + 1);
    // 두 페이지가 만나는 제본선 점은 평균
    return PageShape(
      [...lt.sublist(0, kMid), (lt.last + rt.first) / 2, ...rt.sublist(1)],
      [...lb.sublist(0, kMid), (lb.last + rb.first) / 2, ...rb.sublist(1)],
      true,
    );
  }
  final (top, bottom) = curves(tl, tr, br, bl, kPts);
  return PageShape(top, bottom, false);
}

/// 흰 종이·판들 찾기: 밝고 무채색인 곳 → 덩어리(글씨 구멍 메움) → 색 띠로 갈라진 조각 합치기
/// → 사각형다움·흰 여백으로 판정. 결과는 (채운 마스크, 네 모서리), 읽는 순서.
List<(cv.Mat, List<Offset>)> _findPapers(cv.Mat small) {
  final sw = small.cols, sh = small.rows, n = sw * sh;
  final lab = Uint8List.fromList(cv.cvtColor(small, cv.COLOR_BGR2Lab).data);
  final white = Uint8List(n);
  for (var i = 0; i < n; i++) {
    final a = lab[i * 3 + 1] - 128.0, b = lab[i * 3 + 2] - 128.0;
    white[i] = (lab[i * 3] - 3 * math.sqrt(a * a + b * b)).clamp(0, 255).round();
  }
  final wm = cv.gaussianBlur(cv.Mat.fromList(sh, sw, cv.MatType.CV_8UC1, white), (5, 5), 0);
  final wd = Uint8List.fromList(wm.data);

  // 문턱: 자동(Otsu)과 '가장 흰 곳의 72%' 중 높은 쪽 (조금 밝은 벽이 섞이지 않게)
  final hist = List<int>.filled(256, 0);
  for (final v in wd) {
    hist[v]++;
  }
  var acc = 0, p99 = 255;
  for (var v = 0; v < 256; v++) {
    acc += hist[v];
    if (acc >= n * 0.99) {
      p99 = v;
      break;
    }
  }
  final (otsu, _) = cv.threshold(wm, 0, 255, cv.THRESH_BINARY + cv.THRESH_OTSU);
  final t = math.max(otsu, 0.72 * p99);
  final (_, raw) = cv.threshold(wm, t, 255, cv.THRESH_BINARY);
  final rawD = Uint8List.fromList(raw.data);
  final closed = cv.morphologyEx(raw, cv.MORPH_CLOSE, cv.getStructuringElement(cv.MORPH_RECT, (5, 5)));
  final (contours, _) = cv.findContours(closed, cv.RETR_EXTERNAL, cv.CHAIN_APPROX_SIMPLE);

  // 조각들 (점, 범위)
  final parts = <(List<cv.Point>, Rect)>[];
  for (final c in contours) {
    if (cv.contourArea(c) < n * 0.004) continue;
    final pts = c.toList();
    parts.add((pts, _bounds(pts)));
  }
  // 위아래로 나란하고 폭이 거의 같은 조각 = 색 띠로 갈라진 한 장 → 합친다
  var merged = true;
  while (merged) {
    merged = false;
    outer:
    for (var i = 0; i < parts.length; i++) {
      for (var j = 0; j < parts.length; j++) {
        if (i == j) continue;
        final a = parts[i].$2, b = parts[j].$2;
        if (a.top > b.top) continue; // i가 위
        final ov = math.min(a.right, b.right) - math.max(a.left, b.left);
        if (ov < 0.85 * math.max(a.width, b.width)) continue;
        final gap = b.top - a.bottom;
        if (gap < -5 || gap > 0.6 * math.max(a.height, b.height)) continue;
        final pts = [...parts[i].$1, ...parts[j].$1];
        parts[i] = (pts, _bounds(pts));
        parts.removeAt(j);
        merged = true;
        break outer;
      }
    }
  }

  final docs = <(double, cv.Mat, List<Offset>, Offset)>[];
  for (final (pts, _) in parts) {
    final hull = cv.VecPoint.fromMat(cv.convexHull(cv.VecPoint.fromList(pts)));
    final area = cv.contourArea(hull);
    if (area < n * 0.03) continue;
    final rr = cv.minAreaRect(hull).size;
    final rect = area / math.max(rr.width * rr.height, 1);
    final fm = cv.Mat.zeros(sh, sw, cv.MatType.CV_8UC1);
    cv.drawContours(fm, cv.VecVecPoint.fromList([hull.toList()]), 0, cv.Scalar.all(255), thickness: -1);
    final k = math.max(3, (math.sqrt(area) * 0.04).round());
    final inner = cv.erode(fm, cv.getStructuringElement(cv.MORPH_RECT, (k, k)));
    final fd = Uint8List.fromList(fm.data), id = Uint8List.fromList(inner.data);
    var inside = 0, whiteIn = 0, ring = 0, whiteRing = 0;
    for (var i = 0; i < n; i++) {
      if (fd[i] == 0) continue;
      inside++;
      final wt = rawD[i] > 0;
      if (wt) whiteIn++;
      if (id[i] == 0) {
        ring++;
        if (wt) whiteRing++;
      }
    }
    final fill = whiteIn / math.max(inside, 1);
    // 진짜 종이는 테두리 안쪽에 흰 여백이 둘려 있다 (사진을 꽉 채운 종이는 잴 수 없으니 통과)
    final border = ring == 0 ? 1.0 : whiteRing / ring;
    if (rect < 0.8 || fill < 0.4 || border < 0.6) continue;
    final quad = _quadOf(hull);
    docs.add((area, fm, quad, quad.reduce((a, b) => a + b) / 4));
  }
  if (docs.isEmpty) return [];
  final big = docs.map((d) => d.$1).reduce(math.max);
  docs.removeWhere((d) => d.$1 < big * 0.2);
  // 읽는 순서: 위→아래 줄, 줄 안에서 왼→오
  docs.sort((a, b) {
    final ra = (a.$4.dy / (sh * 0.25)).round(), rb = (b.$4.dy / (sh * 0.25)).round();
    return ra != rb ? ra.compareTo(rb) : a.$4.dx.compareTo(b.$4.dx);
  });
  return [for (final d in docs) (d.$2, d.$3)];
}

Rect _bounds(List<cv.Point> pts) {
  var l = pts.first.x, t = pts.first.y, r = l, b = t;
  for (final p in pts) {
    l = math.min(l, p.x);
    t = math.min(t, p.y);
    r = math.max(r, p.x);
    b = math.max(b, p.y);
  }
  return Rect.fromLTRB(l.toDouble(), t.toDouble(), r.toDouble(), b.toDouble());
}

/// 볼록 껍질을 사각형으로 근사, 안 되면 극점 4개 (좌상·우상·우하·좌하)
List<Offset> _quadOf(cv.VecPoint hull) {
  final peri = cv.arcLength(hull, true);
  for (final k in [0.02, 0.03, 0.05, 0.07, 0.1]) {
    final approx = cv.approxPolyDP(hull, k * peri, true);
    if (approx.length == 4) {
      return orderCorners([for (final p in approx) Offset(p.x.toDouble(), p.y.toDouble())]);
    }
  }
  final pts = [for (final p in hull) Offset(p.x.toDouble(), p.y.toDouble())];
  Offset by(double Function(Offset) f, bool max) => pts.reduce((a, b) => (f(a) > f(b)) == max ? a : b);
  return orderCorners([
    by((p) => p.dx + p.dy, false),
    by((p) => p.dx - p.dy, true),
    by((p) => p.dx + p.dy, true),
    by((p) => p.dx - p.dy, false),
  ]);
}

/// 종이 영역: 종이는 배경보다 밝다 (자동 문턱값). 가장 큰 덩어리와 그 사각형.
(cv.Mat, List<Offset>)? _paperMask(cv.Mat blur) {
  final (_, bin) = cv.threshold(blur, 0, 255, cv.THRESH_BINARY + cv.THRESH_OTSU);
  // 글자·그림 구멍을 메우고 잔티를 지운다
  var mask = cv.morphologyEx(bin, cv.MORPH_CLOSE, cv.getStructuringElement(cv.MORPH_RECT, (15, 15)),
      iterations: 2);
  mask = cv.morphologyEx(mask, cv.MORPH_OPEN, cv.getStructuringElement(cv.MORPH_RECT, (9, 9)));
  mask = _cutByLongEdges(blur, mask);
  final (contours, _) = cv.findContours(mask, cv.RETR_EXTERNAL, cv.CHAIN_APPROX_SIMPLE);

  var bestIdx = -1;
  var bestArea = blur.cols * blur.rows * 0.12; // 너무 작으면 종이가 아니다
  for (var i = 0; i < contours.length; i++) {
    final a = cv.contourArea(contours[i]);
    if (a > bestArea) {
      bestArea = a;
      bestIdx = i;
    }
  }
  if (bestIdx < 0) return null;

  final blob = cv.Mat.zeros(blur.rows, blur.cols, cv.MatType.CV_8UC1);
  cv.drawContours(blob, contours, bestIdx, cv.Scalar.all(255), thickness: -1);

  return (blob, _quadOf(cv.VecPoint.fromMat(cv.convexHull(contours[bestIdx]))));
}

/// 종이와 비슷하게 밝은 바닥·벽이 종이에 붙지 않도록, 길게 이어진 가장자리 선으로 끊는다.
/// (짧은 선 = 글자 테두리는 끊지 않음)
cv.Mat _cutByLongEdges(cv.Mat blur, cv.Mat mask) {
  final edges = cv.dilate(cv.canny(blur, 30, 90), cv.getStructuringElement(cv.MORPH_RECT, (3, 3)));
  final labels = cv.Mat.empty(), stats = cv.Mat.empty(), cents = cv.Mat.empty();
  final n = cv.connectedComponentsWithStats(edges, labels, stats, cents, 8, cv.MatType.CV_32S, -1);
  final minLen = math.max(blur.cols, blur.rows) * 0.15;
  final long = List<bool>.filled(n, false);
  for (var i = 1; i < n; i++) {
    long[i] = math.max(stats.at<int>(i, 2), stats.at<int>(i, 3)) > minLen;
  }
  final lab = Uint8List.fromList(labels.data).buffer.asInt32List();
  final out = Uint8List.fromList(mask.data);
  for (var i = 0; i < out.length; i++) {
    if (long[lab[i]]) out[i] = 0;
  }
  final cut = cv.Mat.fromList(mask.rows, mask.cols, cv.MatType.CV_8UC1, out);
  return cv.morphologyEx(cut, cv.MORPH_OPEN, cv.getStructuringElement(cv.MORPH_RECT, (5, 5)));
}

/// 글자 줄이 가로로 놓인 정도 (가로로 길쭉한 잉크 덩어리 길이의 합).
double _orientScore(cv.Mat img) {
  final s = 600 / math.max(img.cols, img.rows);
  final sm = cv.resize(img, ((img.cols * s).round(), (img.rows * s).round()), interpolation: cv.INTER_AREA);
  final ink = cv.adaptiveThreshold(cv.cvtColor(sm, cv.COLOR_BGR2GRAY), 255, cv.ADAPTIVE_THRESH_MEAN_C,
      cv.THRESH_BINARY_INV, 25, 15);
  final k = math.max(9, sm.cols ~/ 30);
  final lm = cv.morphologyEx(ink, cv.MORPH_CLOSE, cv.getStructuringElement(cv.MORPH_RECT, (k, 1)));
  final labels = cv.Mat.empty(), stats = cv.Mat.empty(), cents = cv.Mat.empty();
  final n = cv.connectedComponentsWithStats(lm, labels, stats, cents, 8, cv.MatType.CV_32S, -1);
  var sum = 0.0;
  for (var i = 1; i < n; i++) {
    final bw = stats.at<int>(i, 2), bh = stats.at<int>(i, 3);
    if (bw > 4 * bh && bw > k * 2) sum += bw;
  }
  return sum;
}

/// 네 점을 좌상, 우상, 우하, 좌하 순으로 정렬.
List<Offset> orderCorners(List<Offset> pts) {
  final c = pts.reduce((a, b) => a + b) / 4;
  final sorted = [...pts]
    ..sort((a, b) => math.atan2(a.dy - c.dy, a.dx - c.dx)
        .compareTo(math.atan2(b.dy - c.dy, b.dx - c.dx)));
  var start = 0;
  for (var i = 1; i < 4; i++) {
    if (sorted[i].dx + sorted[i].dy < sorted[start].dx + sorted[start].dy) start = i;
  }
  return [for (var i = 0; i < 4; i++) sorted[(start + i) % 4]];
}

/// 픽셀 값을 빠르게 읽기 위한 회색 이미지 래퍼.
class _Gray {
  _Gray(cv.Mat m)
      : w = m.cols,
        h = m.rows,
        data = Uint8List.fromList(m.data);

  final int w, h;
  final Uint8List data;

  double at(double x, double y) {
    final xi = x.round().clamp(0, w - 1), yi = y.round().clamp(0, h - 1);
    return data[yi * w + xi].toDouble();
  }

  /// 마스크용: 사진 밖은 종이가 아니다
  bool on(Offset p) {
    final x = p.dx.round(), y = p.dy.round();
    return x >= 0 && y >= 0 && x < w && y < h && data[y * w + x] > 0;
  }
}

/// 가장자리 곡선 추적: 기준점마다 바깥에서 안쪽으로 걸어가며 처음 종이를 만나는 곳.
/// 이웃과 동떨어진 값(잡음)은 이웃 평균으로 바로잡는다.
List<Offset> _traceEdge(_Gray mask, List<Offset> bases, Offset center, double pageH) {
  final n = bases.length;
  final normals = <Offset>[];
  for (var i = 0; i < n; i++) {
    final d = bases[math.min(i + 1, n - 1)] - bases[math.max(i - 1, 0)];
    var nv = Offset(-d.dy, d.dx) / d.distance;
    final toC = center - bases[i];
    if (toC.dx * nv.dx + toC.dy * nv.dy < 0) nv = -nv; // 페이지 안쪽 방향
    normals.add(nv);
  }

  final from = -(pageH * 0.1).round(), to = (pageH * 0.18).round();
  final off = <double>[];
  for (var i = 0; i < n; i++) {
    double? found;
    for (var t = from; t <= to && found == null; t++) {
      final q = bases[i] + normals[i] * t.toDouble();
      // 5픽셀 연속 종이여야 진짜 가장자리 (잡음 제외)
      if (mask.on(q) && [for (var k = 1; k <= 5; k++) mask.on(q + normals[i] * k.toDouble())].every((v) => v)) {
        found = t.toDouble();
      }
    }
    off.add(found ?? 0);
  }

  final limit = pageH * 0.04;
  for (var i = 1; i < n - 1; i++) {
    final expect = (off[i - 1] + off[i + 1]) / 2;
    if ((off[i] - expect).abs() > limit) off[i] = expect;
  }
  return [for (var i = 0; i < n; i++) bases[i] + normals[i] * off[i]];
}

/// 제본선(펼친 책 가운데 골짜기)을 찾는다. 기울어진 직선(위 점, 아래 점)으로.
/// 선 위 점이 양옆보다 어두운 정도의 '중앙값' → 끊김 없이 이어진 깊은 골짜기만 높게 나온다.
/// 글자가 가로지르는 선(양옆에 동시에 잉크)은 제본선이 아니다. 없으면 null.
(Offset, Offset)? _findSpine(_Gray g, _Gray ink, Offset tl, Offset tr, Offset br, Offset bl) {
  double valley(Offset a, Offset b) {
    var best = 0.0;
    for (final d in const [5, 12]) {
      final v = <double>[];
      for (var k = 0; k < 40; k++) {
        final p = Offset.lerp(a, b, 0.1 + 0.8 * k / 39)!;
        if (p.dx < d || p.dx >= g.w - d || p.dy < 0 || p.dy >= g.h) continue;
        v.add(math.min(g.at(p.dx - d, p.dy), g.at(p.dx + d, p.dy)) - g.at(p.dx, p.dy));
      }
      if (v.length > 20) {
        v.sort();
        best = math.max(best, v[v.length ~/ 2]);
      }
    }
    if (best <= 0) return 0;
    var hits = 0;
    for (var k = 0; k < 40; k++) {
      final p = Offset.lerp(a, b, 0.1 + 0.8 * k / 39)!;
      bool any(int from, int to) {
        for (var x = from; x <= to; x++) {
          if (ink.on(Offset(p.dx + x, p.dy))) return true;
        }
        return false;
      }

      if (any(-11, -5) && any(5, 11)) hits++;
    }
    return hits / 40 < 0.2 ? best : 0;
  }

  (Offset, Offset)? best;
  var bestScore = 12.0; // 이보다 얕으면 제본선 그림자가 아니다
  for (var i = 0; i <= 120; i++) {
    final s = 0.08 + 0.84 * i / 120;
    final a = Offset.lerp(tl, tr, s)!;
    final b0 = Offset.lerp(bl, br, s)!;
    for (var db = -60; db <= 60; db += 4) {
      final b = b0 + Offset(db.toDouble(), 0);
      final v = valley(a, b);
      if (v > bestScore) {
        bestScore = v;
        best = (a, b);
      }
    }
  }
  return best;
}

/// 골짜기가 안 보일 때: 글자 덩어리(세로로 본 잉크 분포) 사이의 빈 여백을 제본선으로.
(Offset, Offset)? _inkGapSpine(_Gray ink, Offset tl, Offset tr, Offset br, Offset bl) {
  final w = ink.w, h = ink.h;
  final y0 = (h * .1).round(), y1 = (h * .9).round();
  final col = List<double>.filled(w, 0);
  for (var x = 0; x < w; x++) {
    var c = 0;
    for (var y = y0; y < y1; y++) {
      if (ink.data[y * w + x] > 0) c++;
    }
    col[x] = c / (y1 - y0);
  }
  // 이동 평균으로 부드럽게
  final k = math.max(3, w ~/ 50);
  final sm = List<double>.filled(w, 0);
  for (var x = 0; x < w; x++) {
    var s = 0.0, n = 0;
    for (var j = x - k ~/ 2; j <= x + k ~/ 2; j++) {
      if (j >= 0 && j < w) {
        s += col[j];
        n++;
      }
    }
    sm[x] = s / n;
  }

  // 잉크가 있는 구간들 (좁은 틈은 이어 붙임)
  final runs = <List<int>>[];
  int? start;
  for (var x = 0; x <= w; x++) {
    final on = x < w && sm[x] > 0.02;
    if (on && start == null) start = x;
    if (!on && start != null) {
      if (runs.isNotEmpty && start - runs.last[1] < w * 0.035) {
        runs.last[1] = x;
      } else {
        runs.add([start, x]);
      }
      start = null;
    }
  }
  runs.removeWhere((r) => r[1] - r[0] <= w * 0.03);
  if (runs.length < 2) return null;

  final main = runs.reduce((a, b) => (a[1] - a[0]) >= (b[1] - b[0]) ? a : b);
  final i = runs.indexOf(main);
  final nb = [for (final j in [i - 1, i + 1]) if (j >= 0 && j < runs.length) runs[j]]
      .reduce((a, b) => (a[1] - a[0]) >= (b[1] - b[0]) ? a : b);
  final gx = nb[1] <= main[0] ? (nb[1] + main[0]) / 2 : (main[1] + nb[0]) / 2;

  Offset atX(Offset a, Offset b, double x) {
    final t = b.dx == a.dx ? 0.0 : ((x - a.dx) / (b.dx - a.dx)).clamp(0.0, 1.0);
    return Offset.lerp(a, b, t)!;
  }

  return (atX(tl, tr, gx), atX(bl, br, gx));
}

/// 글자 줄(오선·가사·문장)을 찾아 휜 모양을 재고, 페이지 위·아래 곡선을 만든다.
class _TextLines {
  _TextLines(cv.Mat ink) {
    w = ink.cols;
    h = ink.rows;
    // 가로로 길게 이어 붙여 줄 덩어리로
    final kx = math.max(15, w ~/ 18);
    final k = cv.getStructuringElement(cv.MORPH_RECT, (kx, 1));
    var lm = cv.morphologyEx(ink, cv.MORPH_CLOSE, k);
    lm = cv.morphologyEx(lm, cv.MORPH_OPEN, k);
    final labels = cv.Mat.empty(), stats = cv.Mat.empty(), cents = cv.Mat.empty();
    final n = cv.connectedComponentsWithStats(lm, labels, stats, cents, 8, cv.MatType.CV_32S, -1);
    final lab = Uint8List.fromList(labels.data).buffer.asInt32List();

    for (var i = 1; i < n; i++) {
      final x = stats.at<int>(i, 0), y = stats.at<int>(i, 1);
      final bw = stats.at<int>(i, 2), bh = stats.at<int>(i, 3);
      if (!(bw > w * .12 && bh < h * .05 && bw / math.max(bh, 1) > 8)) continue;
      final pts = <Offset>[];
      for (var cx = x; cx < x + bw; cx += 3) {
        var sum = 0, cnt = 0;
        for (var cy = y; cy < y + bh; cy++) {
          if (lab[cy * w + cx] == i) {
            sum += cy;
            cnt++;
          }
        }
        if (cnt > 0) pts.add(Offset(cx.toDouble(), sum / cnt));
      }
      if (pts.length >= 10) _lines.add(pts);
    }
  }

  late final int w, h;
  final _lines = <List<Offset>>[];

  /// 페이지 사각형 안 줄들로 위·아래 곡선 (각 n점). 쓸 만한 줄이 2개 미만이면 null.
  (List<Offset>, List<Offset>)? edges(Offset tl, Offset tr, Offset br, Offset bl, int n) {
    final topY = (tl.dy + tr.dy) / 2, botY = (bl.dy + br.dy) / 2;
    double rowR(double y) => ((y - topY) / math.max(1, botY - topY)).clamp(0.0, 1.0);
    double pageU(Offset p) {
      final r = rowR(p.dy);
      final lx = Offset.lerp(tl, bl, r)!.dx, rx = Offset.lerp(tr, br, r)!.dx;
      return (p.dx - lx) / math.max(1, rx - lx);
    }

    // 줄마다 y = a·u² + b·u + c 로 맞춤 (u = 페이지 안 가로 위치 0~1)
    final cs = <double>[];
    final ps = <List<double>>[];
    for (final line in _lines) {
      final us = <double>[], ys = <double>[];
      var inside = 0;
      for (final p in line) {
        final u = pageU(p);
        if (u > -0.02 && u < 1.02) {
          inside++;
          us.add(u);
          ys.add(p.dy);
        }
      }
      if (inside < line.length * 0.9) continue; // 제본선을 넘어 옆 페이지와 섞인 줄
      if (us.isEmpty || us.reduce(math.max) - us.reduce(math.min) < 0.5) continue; // 짧은 조각
      final p = _polyfit2(us, ys);
      if (p == null) continue;
      var err = 0.0;
      for (var j = 0; j < us.length; j++) {
        err += (_poly(p, us[j]) - ys[j]).abs();
      }
      if (err / us.length > 3) continue;
      final c = _poly(p, 0.5);
      cs.add(c);
      ps.add([p[0], p[1], p[2] - c]); // 가운데에서 0이 되는 '모양'
    }
    if (cs.length < 2) return null;

    // 모양이 높이(c)에 따라 선형으로 변한다고 보고 맞춘다 (튀는 줄은 빼고 다시)
    var keep = List.filled(cs.length, true);
    late List<List<double>> coef; // [계수][0=절편,1=기울기]
    for (var it = 0; it < 3; it++) {
      coef = [for (var j = 0; j < 3; j++) _linreg(cs, [for (final p in ps) p[j]], keep)];
      final errs = <double>[];
      for (var i = 0; i < cs.length; i++) {
        final pred = [for (var j = 0; j < 3; j++) coef[j][0] + coef[j][1] * cs[i]];
        var e = 0.0;
        for (var t = 0; t <= 8; t++) {
          final u = t / 8;
          e = math.max(e, (_poly(ps[i], u) - _poly(pred, u)).abs());
        }
        errs.add(e);
      }
      final sorted = [...errs]..sort();
      final lim = math.max(2.0, sorted[sorted.length ~/ 2] * 2.5);
      keep = [for (final e in errs) e < lim];
      if (keep.where((k) => k).length < 2) return null;
    }
    final kept = [for (var i = 0; i < cs.length; i++) if (keep[i]) cs[i]];
    final lo = kept.reduce(math.min), hi = kept.reduce(math.max);

    // 높이 Y의 줄 모양으로 한 줄(n점) 만들기. 글자 영역 밖은 가장 바깥 줄 모양 유지.
    List<Offset> row(double y) {
      final yc = y.clamp(lo, hi);
      final s = [for (var j = 0; j < 3; j++) coef[j][0] + coef[j][1] * yc];
      final r = rowR(y);
      final lx = Offset.lerp(tl, bl, r)!.dx, rx = Offset.lerp(tr, br, r)!.dx;
      return [
        for (var i = 0; i < n; i++)
          Offset(lx + (rx - lx) * i / (n - 1), y + _poly(s, i / (n - 1))),
      ];
    }

    return (row(topY), row(botY));
  }
}

double _poly(List<double> p, double u) => (p[0] * u + p[1]) * u + p[2];

/// 2차 최소제곱 맞춤 → [a, b, c] (y = a·u² + b·u + c)
List<double>? _polyfit2(List<double> u, List<double> y) {
  // 정규방정식 (3x3)
  final s = List<double>.filled(5, 0), t = List<double>.filled(3, 0);
  for (var i = 0; i < u.length; i++) {
    var p = 1.0;
    for (var k = 0; k < 5; k++) {
      s[k] += p;
      if (k < 3) t[k] += p * y[i];
      p *= u[i];
    }
  }
  // [s4 s3 s2][a]   [t2]
  // [s3 s2 s1][b] = [t1]
  // [s2 s1 s0][c]   [t0]
  final m = [
    [s[4], s[3], s[2], t[2]],
    [s[3], s[2], s[1], t[1]],
    [s[2], s[1], s[0], t[0]],
  ];
  for (var c = 0; c < 3; c++) {
    var piv = c;
    for (var r = c + 1; r < 3; r++) {
      if (m[r][c].abs() > m[piv][c].abs()) piv = r;
    }
    if (m[piv][c].abs() < 1e-9) return null;
    final tmp = m[c];
    m[c] = m[piv];
    m[piv] = tmp;
    for (var r = 0; r < 3; r++) {
      if (r == c) continue;
      final f = m[r][c] / m[c][c];
      for (var k = c; k < 4; k++) {
        m[r][k] -= f * m[c][k];
      }
    }
  }
  return [m[0][3] / m[0][0], m[1][3] / m[1][1], m[2][3] / m[2][2]];
}

/// 단순 선형 회귀 y = a + b·x (keep인 점만) → [a, b]
List<double> _linreg(List<double> x, List<double> y, List<bool> keep) {
  var n = 0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
  for (var i = 0; i < x.length; i++) {
    if (!keep[i]) continue;
    n++;
    sx += x[i];
    sy += y[i];
    sxx += x[i] * x[i];
    sxy += x[i] * y[i];
  }
  final d = n * sxx - sx * sx;
  if (n == 0) return [0, 0];
  if (d.abs() < 1e-9) return [sy / n, 0];
  final b = (n * sxy - sx * sy) / d;
  return [(sy - b * sx) / n, b];
}

// ───────────────────────── 펴기 ─────────────────────────

const _segSamples = 40; // 조절점 사이 곡선 샘플 수

/// 조절점을 지나는 부드러운 곡선(Catmull-Rom)을 촘촘한 점들로 만든다.
/// 조절점 k는 결과의 k * _segSamples 번째 점이다.
List<Offset> sampleCurve(List<Offset> c) {
  final out = <Offset>[];
  for (var i = 0; i < c.length - 1; i++) {
    final p0 = c[math.max(i - 1, 0)], p1 = c[i], p2 = c[i + 1], p3 = c[math.min(i + 2, c.length - 1)];
    for (var k = 0; k < _segSamples; k++) {
      final t = k / _segSamples, t2 = t * t, t3 = t2 * t;
      out.add((p1 * 2 +
              (p2 - p0) * t +
              (p0 * 2 - p1 * 5 + p2 * 4 - p3) * t2 +
              (p1 * 3 - p0 - p2 * 3 + p3) * t3) *
          0.5);
    }
  }
  out.add(c.last);
  return out;
}

/// 곡선 위에서 길이 비율 u(0~1) 지점의 좌표.
Offset _atLength(List<Offset> pts, List<double> cum, double u) {
  final target = u * cum.last;
  var i = 1;
  while (i < cum.length - 1 && cum[i] < target) {
    i++;
  }
  final seg = cum[i] - cum[i - 1];
  final t = seg == 0 ? 0.0 : (target - cum[i - 1]) / seg;
  return Offset.lerp(pts[i - 1], pts[i], t)!;
}

List<double> _cumLength(List<Offset> pts) {
  final cum = [0.0];
  for (var i = 1; i < pts.length; i++) {
    cum.add(cum.last + (pts[i] - pts[i - 1]).distance);
  }
  return cum;
}

/// 휘어진 위·아래 가장자리 사이를 격자로 나눠 평평한 직사각형으로 편다.
cv.Mat _dewarp(cv.Mat img, List<Offset> top, List<Offset> bottom,
    [Offset bowL = Offset.zero, Offset bowR = Offset.zero]) {
  final cumT = _cumLength(top), cumB = _cumLength(bottom);
  final outW = ((cumT.last + cumB.last) / 2).round();
  final outH = (((bottom.first - top.first).distance +
              (bottom.last - top.last).distance +
              (bottom[bottom.length ~/ 2] - top[top.length ~/ 2]).distance) /
          3)
      .round();

  // 8px 간격의 성긴 격자에서 계산하고 확대 (선형 보간이므로 결과는 같다)
  const step = 8;
  final gw = outW ~/ step + 2, gh = outH ~/ step + 2;
  final mx = Float32List(gw * gh), my = Float32List(gw * gh);
  for (var gx = 0; gx < gw; gx++) {
    final u = math.min(gx * step / (outW - 1), 1.0);
    final t = _atLength(top, cumT, u), b = _atLength(bottom, cumB, u);
    final bow = bowL * (1 - u) + bowR * u; // 좌우 변이 휜 만큼 안쪽 격자도 같이 휜다
    for (var gy = 0; gy < gh; gy++) {
      final v = math.min(gy * step / (outH - 1), 1.0);
      final p = Offset.lerp(t, b, v)! + bow * (4 * v * (1 - v));
      mx[gy * gw + gx] = p.dx;
      my[gy * gw + gx] = p.dy;
    }
  }
  final sw = (gw - 1) * step + 1, sh = (gh - 1) * step + 1;
  final mapX = cv.resize(cv.Mat.fromList(gh, gw, cv.MatType.CV_32FC1, mx), (sw, sh));
  final mapY = cv.resize(cv.Mat.fromList(gh, gw, cv.MatType.CV_32FC1, my), (sw, sh));
  final full = cv.remap(img, mapX, mapY, cv.INTER_CUBIC, borderMode: cv.BORDER_REPLICATE);
  return full.region(cv.Rect(0, 0, outW, outH)).clone();
}

/// 색 처리.
/// 필터 적용. [strength] 0~1: 0이면 원본, 1이면 필터 최대.
cv.Mat _applyMode(cv.Mat out, ScanMode mode, [double strength = 1]) {
  if (mode == ScanMode.original || strength <= 0) return out;
  if (mode == ScanMode.bright) {
    return out.convertTo(cv.MatType.CV_8UC3, alpha: 1 + 0.3 * strength, beta: 50 * strength);
  }
  final gray = cv.cvtColor(out, cv.COLOR_BGR2GRAY);
  // 배경(종이) 밝기를 추정해서 나누면 그림자와 조명 얼룩이 사라진다
  cv.Mat bgOf(cv.Mat m) =>
      cv.medianBlur(cv.dilate(m, cv.getStructuringElement(cv.MORPH_RECT, (7, 7))), 21);
  final f = switch (mode) {
    ScanMode.magic => () {
        final flat = cv.divide(out, cv.cvtColor(bgOf(gray), cv.COLOR_GRAY2BGR), scale: 255);
        // 매직: 그림자 제거 + 대비·채도를 살짝 올림
        return flat.convertTo(cv.MatType.CV_8UC3, alpha: 1.25, beta: -45);
      }(),
    ScanMode.shadow => () {
        // 색은 그대로 두고 채널마다 그림자만 걷어낸다
        final ch = cv.split(out);
        final fixed = [for (final c in ch) cv.divide(c, bgOf(c), scale: 245)];
        return cv.merge(cv.VecMat.fromList(fixed));
      }(),
    ScanMode.gray => cv.cvtColor(cv.divide(gray, bgOf(gray), scale: 255), cv.COLOR_GRAY2BGR),
    ScanMode.grayscale => cv.cvtColor(gray, cv.COLOR_GRAY2BGR),
    ScanMode.bw => cv.cvtColor(
        cv.adaptiveThreshold(cv.divide(gray, bgOf(gray), scale: 255), 255, cv.ADAPTIVE_THRESH_GAUSSIAN_C,
            cv.THRESH_BINARY, 31, 10),
        cv.COLOR_GRAY2BGR),
    ScanMode.invert => cv.bitwiseNOT(out),
    ScanMode.original || ScanMode.bright => out,
  };
  if (strength >= 0.999) return f;
  // 강도: 원본과 섞는다
  return cv.addWeighted(out, 1 - strength, f, strength, 0);
}

/// 글자 인식(OCR)용 이미지 묶음. 여러 방식으로 만들어 두고 가장 잘 읽히는 쪽을 쓴다.
/// 결과: 묶음 이름 → [(PNG, 배율, 페이지에서의 x, y 위치)] (배율·위치로 페이지 좌표에 되돌린다)
Future<Map<String, List<(Uint8List, double, double, double)>>> ocrImages((Uint8List, int) args) async {
  final (flat, quarterTurns) = args;
  var img = cv.imdecode(flat, cv.IMREAD_COLOR);
  final r = quarterTurns % 4;
  if (r != 0) {
    img = cv.rotate(img, const [0, cv.ROTATE_90_CLOCKWISE, cv.ROTATE_180, cv.ROTATE_90_COUNTERCLOCKWISE][r]);
  }
  final w = img.cols, h = img.rows;

  // 그림자를 걷어낸 회색 (대비가 또렷해진다)
  final gray = cv.cvtColor(img, cv.COLOR_BGR2GRAY);
  final bg = cv.medianBlur(cv.dilate(gray, cv.getStructuringElement(cv.MORPH_RECT, (7, 7))), 21);
  final clean = cv.divide(gray, bg, scale: 255);

  (Uint8List, double, double, double) fit(cv.Mat m, double target, double ox, double oy) {
    final s = target / math.max(m.cols, m.rows);
    final out = (s - 1).abs() < 0.02
        ? m
        : cv.resize(m, ((m.cols * s).round(), (m.rows * s).round()),
            interpolation: s < 1 ? cv.INTER_AREA : cv.INTER_CUBIC);
    return (cv.imencode('.png', out).$2, s, ox, oy);
  }

  final res = <String, List<(Uint8List, double, double, double)>>{
    'clean': [fit(clean, math.min(2400.0, math.max(w, h).toDouble()), 0, 0)],
    'color': [fit(img, math.min(2400.0, math.max(w, h).toDouble()), 0, 0)],
  };
  // 위·아래 반씩 나눠 크게 확대 (작은 글씨에 효과적). 겹치는 띠 10%
  if (math.max(w, h) >= 1200) {
    final cut = (h * 0.55).round(), from = (h * 0.45).round();
    res['tiles'] = [
      fit(clean.region(cv.Rect(0, 0, w, cut)).clone(), 2400, 0, 0),
      fit(clean.region(cv.Rect(0, from, w, h - from)).clone(), 2400, 0, from.toDouble()),
    ];
  }
  return res;
}

/// isolate에서 실행된다: 윤곽대로 편 원본 색 JPG 목록 (양면이면 왼쪽, 오른쪽 2장).
/// 필터와 회전은 이 결과 위에 [renderPage]로 따로 입힌다.
Future<List<Uint8List>> warpFlat((Uint8List, PageShape) args) async {
  final (jpg, shape) = args;
  final img = cv.imdecode(jpg, cv.IMREAD_COLOR);
  final top = sampleCurve(shape.top), bottom = sampleCurve(shape.bottom);

  // 양면이면 제본선 쪽 변은 휘지 않는다
  final parts = shape.spread
      ? [
          (top.sublist(0, kMid * _segSamples + 1), bottom.sublist(0, kMid * _segSamples + 1), shape.leftBow, Offset.zero),
          (top.sublist(kMid * _segSamples), bottom.sublist(kMid * _segSamples), Offset.zero, shape.rightBow),
        ]
      : [(top, bottom, shape.leftBow, shape.rightBow)];

  return [for (final (t, b, bl, br) in parts) _encode(_dewarp(img, t, b, bl, br))];
}

/// isolate에서 실행된다: 편 이미지에 필터·회전 적용. maxSide를 주면 미리보기용으로 작게.
Future<Uint8List> renderPage((Uint8List, ScanMode, int, int?, double) args) async {
  final (flat, mode, quarterTurns, maxSide, strength) = args;
  var img = cv.imdecode(flat, cv.IMREAD_COLOR);
  if (maxSide != null) {
    final s = maxSide / math.max(img.cols, img.rows);
    if (s < 1) img = cv.resize(img, ((img.cols * s).round(), (img.rows * s).round()), interpolation: cv.INTER_AREA);
  }
  img = _applyMode(img, mode, strength);
  final r = quarterTurns % 4;
  if (r != 0) {
    img = cv.rotate(img, const [0, cv.ROTATE_90_CLOCKWISE, cv.ROTATE_180, cv.ROTATE_90_COUNTERCLOCKWISE][r]);
  }
  return _encode(img);
}

/// isolate에서 실행된다: 촬영 직후 자동 처리 (검출 → 펴기). 결과는 (검출, 편 이미지들).
Future<List<(Detection, List<Uint8List>)>> autoScan(String path) async {
  return [
    for (final det in await detectPages(path)) (det, await warpFlat((det.jpg, det.shape))),
  ];
}

Uint8List _encode(cv.Mat m) =>
    cv.imencode('.jpg', m, params: cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 92])).$2;

/// isolate에서 실행된다: 저장용 변환. (원본 JPG, 'jpg'|'png', 긴 변 최대 픽셀, JPG 화질)
Future<Uint8List> transcode((Uint8List, String, int?, int) args) async {
  final (jpg, ext, maxSide, quality) = args;
  var img = cv.imdecode(jpg, cv.IMREAD_COLOR);
  if (maxSide != null) {
    final s = maxSide / math.max(img.cols, img.rows);
    if (s < 1) img = cv.resize(img, ((img.cols * s).round(), (img.rows * s).round()), interpolation: cv.INTER_AREA);
  }
  return ext == 'png'
      ? cv.imencode('.png', img).$2
      : cv.imencode('.jpg', img, params: cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, quality])).$2;
}

/// isolate에서 실행된다: 사용자가 놓은 모서리를 근처의 실제 종이 모서리에 붙인다.
/// (원본 JPG, 네 모서리 [좌상·우상·우하·좌하] 원본 좌표, 옮긴 모서리 번호들) → 모서리 번호별 붙을 위치
Future<Map<int, Offset>> snapCorners((Uint8List, List<Offset>, List<int>) args) async {
  final (jpg, quad, idxs) = args;
  final img = cv.imdecode(jpg, cv.IMREAD_COLOR);
  if (img.isEmpty) return {};
  final g = _Grad(img, 1.0); // 원본 → 고해상도(긴 변 1600)
  final q = [for (final p in quad) p * g.s];
  final out = <int, Offset>{};
  for (final i in idxs) {
    // 붙은 위치로 다시 맞추기를 몇 번 반복하면 더 정확해진다
    for (var it = 0; it < 1; it++) {
      final p = _snapOne(g, q, i);
      if (p == null) break;
      final moved = (p - q[i]).distance;
      q[i] = p; // 다음 모서리는 붙은 위치 기준으로
      out[i] = p / g.s;
      if (moved < 1.5) break;
    }
  }
  return out;
}

/// 세 가지 방법으로 모서리 후보를 찾아 '투표'한다.
/// 1) L자: 곧은 선분 두 개가 실제로 꺾여 만나는 점 (색과 무관, 가장 정밀)
/// 2) 종이 색 경계  3) 흰 종이 경계
/// 두 방법 이상이 같은 자리를 가리키면 그 자리, 갈리면 종이 색 → L자 → 흰 종이 순서.
Offset? _snapOne(_Grad g, List<Offset> q, int idx) {
  final pl = _snapL(g, q, idx);
  final pc = _snapBy(g, q, idx, byColor: true);
  final pe = _snapBy(g, q, idx, byColor: false);
  final cands = [?pl, ?pc, ?pe];
  for (var i = 0; i < cands.length; i++) {
    for (var j = 0; j < cands.length; j++) {
      if (i != j && (cands[i] - cands[j]).distance < 8) return cands[i];
    }
  }
  return pc ?? pl ?? pe;
}

/// L자 모서리: 모서리 주변에서 두 변 방향의 곧은 선분을 찾아, 끝이 실제로 만나는 교점.
/// 바깥쪽(종이 끝)에 가까운 모서리를 우대한다 (안쪽 색 띠의 모서리에 속지 않게).
Offset? _snapL(_Grad g, List<Offset> q, int idx) {
  final c = q[idx];
  final center = q.reduce((a, b) => a + b) / 4;
  final diag = ((q[2] - q[0]).distance + (q[3] - q[1]).distance) / 2;
  final r = diag * 0.15;
  final nb = [q[(idx + 3) % 4], q[(idx + 1) % 4]];
  final area = [c, c + (nb[0] - c) * 0.6, c + (nb[1] - c) * 0.6];
  final x0 = math.max(0, (area.map((p) => p.dx).reduce(math.min) - r).floor());
  final y0 = math.max(0, (area.map((p) => p.dy).reduce(math.min) - r).floor());
  final x1 = math.min(g.w, (area.map((p) => p.dx).reduce(math.max) + r).ceil());
  final y1 = math.min(g.h, (area.map((p) => p.dy).reduce(math.max) + r).ceil());
  if (x1 - x0 < 10 || y1 - y0 < 10) return null;
  final roi = g.edges.region(cv.Rect(x0, y0, x1 - x0, y1 - y0)).clone();
  final lm = cv.HoughLinesP(roi, 1, math.pi / 180, 30, minLineLength: diag * 0.06, maxLineGap: 10);
  if (lm.isEmpty) return null;
  final raw = Uint8List.fromList(lm.data).buffer.asInt32List();
  final segs = <(Offset, Offset)>[
    for (var i = 0; i + 3 < raw.length; i += 4)
      (Offset(raw[i] + x0.toDouble(), raw[i + 1] + y0.toDouble()),
          Offset(raw[i + 2] + x0.toDouble(), raw[i + 3] + y0.toDouble())),
  ];

  double segDist(Offset p, Offset a, Offset b) {
    final ab = b - a, l2 = ab.dx * ab.dx + ab.dy * ab.dy;
    final t = l2 == 0 ? 0.0 : (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / l2).clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  final cands = [<(Offset, Offset)>[], <(Offset, Offset)>[]];
  for (var e = 0; e < 2; e++) {
    final d = nb[e] - c;
    final angE = math.atan2(d.dy, d.dx);
    for (final (a, b) in segs) {
      final v = b - a;
      var da = (math.atan2(v.dy, v.dx) - angE + math.pi / 2) % math.pi - math.pi / 2;
      if (da.abs() > 18 * math.pi / 180) continue;
      final mid = (a + b) / 2;
      if (segDist(mid, c, nb[e]) > r && (mid - c).distance > r * 2) continue;
      cands[e].add((a, b));
    }
  }
  Offset? best;
  var bs = double.negativeInfinity;
  for (final (a1, b1) in cands[0]) {
    for (final (a2, b2) in cands[1]) {
      final p = _intersect((a1, b1 - a1), (a2, b2 - a2));
      if (p == null || (p - c).distance > r) continue;
      final g1 = segDist(p, a1, b1), g2 = segDist(p, a2, b2);
      if (g1 > diag * 0.04 || g2 > diag * 0.04) continue; // 끝이 만나야 진짜 모서리
      final l1 = (b1 - a1).distance, l2 = (b2 - a2).distance;
      final outward = (p - center).distance - (c - center).distance;
      final score = math.min(l1, l2) + 0.5 * (l1 + l2) - 2 * (g1 + g2) - 0.6 * (p - c).distance + 1.5 * outward;
      if (score > bs) {
        bs = score;
        best = p;
      }
    }
  }
  return best;
}

/// 종이 판정 기준: 값이 '종이다울수록 크게' 나오는 함수와 문턱.
class _PaperModel {
  _PaperModel(this.paperness, this.inT, this.gap, this.minDiff);

  final double Function(Offset) paperness;
  final double inT, gap, minDiff;
}

/// 사각형 [q] 안쪽 표본으로 종이의 색(또는 흰색)을 알아내 '종이다움' 판정 기준을 만든다.
_PaperModel? _paperModel(_Grad g, List<Offset> q, {required bool byColor}) {
  final center = q.reduce((a, b) => a + b) / 4;
  // 사각형 안쪽(가운데 60%)에서 표본
  final inner = <Offset>[];
  for (var i = 0; i <= 20; i++) {
    for (var j = 0; j <= 20; j++) {
      final top = Offset.lerp(q[0], q[1], i / 20)!, bot = Offset.lerp(q[3], q[2], i / 20)!;
      inner.add(center + (Offset.lerp(top, bot, j / 20)! - center) * 0.6);
    }
  }

  if (byColor) {
    // 종이 색 = 안쪽에서 밝은 쪽 절반의 중앙값 (글씨 제외)
    final px = <List<double>>[];
    for (final p in inner) {
      final x = p.dx.round(), y = p.dy.round();
      if (x < 0 || y < 0 || x >= g.w || y >= g.h) continue;
      final i = (y * g.w + x) * 3;
      px.add([g.lab[i].toDouble(), g.lab[i + 1].toDouble(), g.lab[i + 2].toDouble()]);
    }
    if (px.length < 20) return null;
    px.sort((a, b) => a[0].compareTo(b[0]));
    final bright = px.sublist(px.length ~/ 2);
    double med(int k) => (bright.map((e) => e[k]).toList()..sort())[bright.length ~/ 2];
    final pc = [med(0), med(1), med(2)];
    final d = bright.map((e) {
      final dl = (e[0] - pc[0]) * 0.5, da = e[1] - pc[1], db = e[2] - pc[2];
      return math.sqrt(dl * dl + da * da + db * db);
    }).toList()
      ..sort();
    final dlim = math.max(12.0, d[(d.length * 0.75).floor()] * 1.3);
    // 거리 → '종이다움' (작을수록 종이)
    return _PaperModel((p) => -g.distAt(p, pc), -dlim, 15, 20);
  } else {
    final w = inner.map(g.whiteAt).toList()..sort();
    return _PaperModel(g.whiteAt, 0.8 * w[(w.length * 0.75).floor()], 25, 35);
  }
}

/// [byColor]: 종이 자체의 색 기준 (흰색·색 종이 모두). 아니면 '흰 종이' 기준.
Offset? _snapBy(_Grad g, List<Offset> q, int idx, {required bool byColor}) {
  final c = q[idx];
  final center = q.reduce((a, b) => a + b) / 4;
  final diag = ((q[2] - q[0]).distance + (q[3] - q[1]).distance) / 2;

  final model = _paperModel(g, q, byColor: byColor);
  if (model == null) return null;
  final paperness = model.paperness;
  final inT = model.inT, gap = model.gap, minDiff = model.minDiff;

  // 이 모서리에서 이웃 모서리까지 변 전체를 보며 실제 테두리를 찾아 직선으로
  (Offset, Offset)? edgeNear(Offset other) {
    final d = other - c, len = d.distance;
    if (len < 10) return null;
    final t = d / len;
    var n = Offset(-t.dy, t.dx);
    final mid = c + d * 0.3;
    if ((center - mid).dx * n.dx + (center - mid).dy * n.dy < 0) n = -n;
    final band = math.max(14, (diag * 0.10).round()); // 대충 놓아도 찾도록 넓게
    final pts = <Offset>[];
    for (var k = 0; k < 40; k++) {
      final p = c + d * (0.03 + 0.92 * k / 39);
      // 바깥 → 안쪽으로 걸으며 '안쪽은 종이처럼 희고 바깥은 종이가 아닌' 첫 경계 = 종이 테두리
      // (안쪽 큰 글씨, 바깥 벽 타일 줄눈, 옆에 붙은 다른 종이에 속지 않게)
      final prof = [for (var j = -band - 8; j <= band + 8; j++) paperness(p + n * j.toDouble())];
      double mean(int a, int b) {
        var s = 0.0;
        for (var i = a; i < b; i++) {
          s += prof[i];
        }
        return s / (b - a);
      }

      for (var i = 8; i < prof.length - 8; i++) {
        final inside = mean(i + 2, i + 7), outside = mean(i - 6, i - 1);
        if (inside > inT && outside < inT - gap && inside - outside > minDiff) {
          pts.add(p + n * (i - band - 8).toDouble());
          break;
        }
      }
    }
    return pts.length < 10 ? null : _fitLine(pts);
  }

  final l1 = edgeNear(q[(idx + 3) % 4]), l2 = edgeNear(q[(idx + 1) % 4]);
  Offset? p;
  if (l1 != null && l2 != null) {
    p = _intersect(l1, l2);
  } else if (l1 != null || l2 != null) {
    // 한 변만 찾았으면 그 선 위의 가장 가까운 점으로
    final (m, dir) = (l1 ?? l2)!;
    final along = (c - m).dx * dir.dx + (c - m).dy * dir.dy;
    p = m + dir * along;
  }
  if (p == null || (p - c).distance > diag * 0.15) return null;
  return p;
}

/// isolate에서 실행된다: 페이지 위에 서명(투명 PNG)들을 얹는다.
/// 서명마다 (PNG, 왼쪽, 위, 너비, 높이 [0~1 비율], 회전 90도 단위)
Future<Uint8List> stampPage((Uint8List, List<(Uint8List, double, double, double, double, int)>) args) async {
  final (jpg, stamps) = args;
  final page = cv.imdecode(jpg, cv.IMREAD_COLOR);
  final pw = page.cols, ph = page.rows;
  final pd = Uint8List.fromList(page.data);
  _blendStamps(pd, pw, ph, stamps);
  return _encode(cv.Mat.fromList(ph, pw, cv.MatType.CV_8UC3, pd));
}

/// 투명 PNG들을 BGR 바이트 위에 섞는다 (서명과 글자 상자가 함께 쓴다).
void _blendStamps(Uint8List pd, int pw, int ph, List<(Uint8List, double, double, double, double, int)> stamps) {
  for (final (png, l, t, w, h, turns) in stamps) {
    var s = cv.imdecode(png, cv.IMREAD_UNCHANGED);
    if (s.isEmpty || s.channels != 4) continue;
    final r = turns % 4;
    if (r != 0) {
      s = cv.rotate(s, const [0, cv.ROTATE_90_CLOCKWISE, cv.ROTATE_180, cv.ROTATE_90_COUNTERCLOCKWISE][r]);
    }
    final x0 = (l * pw).round(), y0 = (t * ph).round();
    final sw = math.max(1, (w * pw).round()), sh = math.max(1, (h * ph).round());
    s = cv.resize(s, (sw, sh), interpolation: cv.INTER_AREA);
    final sd = s.data;
    for (var y = 0; y < sh; y++) {
      final py = y0 + y;
      if (py < 0 || py >= ph) continue;
      for (var x = 0; x < sw; x++) {
        final px = x0 + x;
        if (px < 0 || px >= pw) continue;
        final si = (y * sw + x) * 4, a = sd[si + 3] / 255.0;
        if (a <= 0) continue;
        final di = (py * pw + px) * 3;
        for (var c = 0; c < 3; c++) {
          pd[di + c] = (pd[di + c] * (1 - a) + sd[si + c] * a).round();
        }
      }
    }
  }
}

/// isolate에서 실행된다: 페이지 위에 주석을 얹는다.
/// (이미 필터·회전이 입혀진 JPG, 페이지 회전 수, 선 주석들, 글자 상자들 (PNG, 화면 기준 왼쪽·위·너비·높이, PNG 를 더 돌릴 90도 수))
/// 선 그리기는 순수 Dart(annotation_geom.dart)라 PC 에서 시험한다.
Future<Uint8List> annotatePage(
    (Uint8List, int, List<Annotation>, List<(Uint8List, double, double, double, double, int)>) args) async {
  final (jpg, turns, strokes, texts) = args;
  final page = cv.imdecode(jpg, cv.IMREAD_COLOR);
  final pw = page.cols, ph = page.rows;
  final pd = Uint8List.fromList(page.data);
  paintStrokes(pd, pw, ph, turns, strokes);
  _blendStamps(pd, pw, ph, texts);
  return _encode(cv.Mat.fromList(ph, pw, cv.MatType.CV_8UC3, pd));
}

/// isolate에서 실행된다: 자동 정리 — 손가락 지우기, 그림자·빛 반사 고르게.
Future<Uint8List> cleanPage(Uint8List flat) async {
  var img = cv.imdecode(flat, cv.IMREAD_COLOR);
  // 0) 빛 반사: 번쩍이는 하이라이트는 주변 종이로 먼저 메운다 (바탕 추정이 흔들리지 않게)
  img = _inpaintGlare(img).$1;
  final w = img.cols, h = img.rows, n = w * h;

  // 종이 바탕 추정: 글씨(어두운 점)를 지우고 크게 흐림 → 그 자리의 종이 색
  final k = math.max(9, (math.max(w, h) / 120).round() | 1);
  final bg = cv.medianBlur(cv.dilate(img, cv.getStructuringElement(cv.MORPH_RECT, (k, k))), 41);

  // 1) 손가락: 사진 가장자리에서 들어온 피부색 덩어리
  final ycc = Uint8List.fromList(cv.cvtColor(img, cv.COLOR_BGR2YCrCb).data);
  final skin = Uint8List(n);
  for (var i = 0; i < n; i++) {
    final y = ycc[i * 3], cr = ycc[i * 3 + 1], cb = ycc[i * 3 + 2];
    if (y > 40 && cr > 135 && cr < 180 && cb > 77 && cb < 130) skin[i] = 255;
  }
  var sm = cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, skin);
  sm = cv.morphologyEx(sm, cv.MORPH_OPEN, cv.getStructuringElement(cv.MORPH_RECT, (5, 5)));
  sm = cv.morphologyEx(sm, cv.MORPH_CLOSE, cv.getStructuringElement(cv.MORPH_RECT, (11, 11)));
  final labels = cv.Mat.empty(), stats = cv.Mat.empty(), cents = cv.Mat.empty();
  final cnt = cv.connectedComponentsWithStats(sm, labels, stats, cents, 8, cv.MatType.CV_32S, -1);
  final finger = List<bool>.filled(cnt, false);
  for (var i = 1; i < cnt; i++) {
    final x = stats.at<int>(i, 0), y = stats.at<int>(i, 1);
    final bw = stats.at<int>(i, 2), bh = stats.at<int>(i, 3), area = stats.at<int>(i, 4);
    final touches = x <= 3 || y <= 3 || x + bw >= w - 3 || y + bh >= h - 3;
    finger[i] = touches && area > n * 0.001 && area < n * 0.25;
  }
  if (finger.contains(true)) {
    final lab = Uint8List.fromList(labels.data).buffer.asInt32List();
    final m = Uint8List(n);
    for (var i = 0; i < n; i++) {
      if (finger[lab[i]]) m[i] = 255;
    }
    final mask = cv.dilate(cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, m),
        cv.getStructuringElement(cv.MORPH_ELLIPSE, (17, 17)));
    // 손가락 자리는 주변 종이 색으로 메운다
    final md = mask.data, id = Uint8List.fromList(img.data), bd = bg.data;
    for (var i = 0; i < n; i++) {
      if (md[i] > 0) {
        id[i * 3] = bd[i * 3];
        id[i * 3 + 1] = bd[i * 3 + 1];
        id[i * 3 + 2] = bd[i * 3 + 2];
      }
    }
    img = cv.Mat.fromList(h, w, cv.MatType.CV_8UC3, id);
  }

  // 2) 그림자: 채널마다 종이 바탕으로 나눠 밝기를 고르게 (색은 유지)
  final ch = cv.split(img), bch = cv.split(bg);
  final flatCh = [for (var c = 0; c < 3; c++) cv.divide(ch[c], bch[c], scale: 240)];
  final even = cv.merge(cv.VecMat.fromList(flatCh));
  // 원래 사진 느낌을 조금 남긴다
  return _encode(cv.addWeighted(img, 0.25, even, 0.75, 0));
}

/// isolate에서 실행된다: 카메라 미리보기 한 장면(밝기 평면)에서 종이 윤곽을 빠르게 찾는다.
/// (Y 바이트, 너비, 높이, 한 줄 바이트 수, 센서 회전) →
/// (화면 기준 0~1 네 모서리 [없으면 null], 장면 요약 16×16 밝기 — 움직임 판단용)
Future<(List<Offset>?, Uint8List)> liveDetect((Uint8List, int, int, int, int) args) async {
  final (y, w, h, stride, sensor) = args;
  // 줄 끝 여백이 있으면 잘라서 이어 붙인다
  final buf = stride == w
      ? y
      : Uint8List.fromList([for (var r = 0; r < h; r++) ...y.sublist(r * stride, r * stride + w)]);
  var g = cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, buf);
  final s = 320 / math.max(w, h);
  g = cv.resize(g, ((w * s).round(), (h * s).round()), interpolation: cv.INTER_AREA);
  // 센서는 보통 가로로 누워 있다 → 화면(세로) 방향으로 돌린다
  final r = (sensor ~/ 90) % 4;
  if (r != 0) {
    g = cv.rotate(g, const [0, cv.ROTATE_90_CLOCKWISE, cv.ROTATE_180, cv.ROTATE_90_COUNTERCLOCKWISE][r]);
  }
  final gw = g.cols, gh = g.rows;
  final sig = Uint8List.fromList(cv.resize(g, (16, 16), interpolation: cv.INTER_AREA).data);

  final blur = cv.gaussianBlur(g, (5, 5), 0);
  final (_, bin) = cv.threshold(blur, 0, 255, cv.THRESH_BINARY + cv.THRESH_OTSU);
  final m = cv.morphologyEx(bin, cv.MORPH_CLOSE, cv.getStructuringElement(cv.MORPH_RECT, (9, 9)));
  final (contours, _) = cv.findContours(m, cv.RETR_EXTERNAL, cv.CHAIN_APPROX_SIMPLE);
  var best = -1;
  var bestA = gw * gh * 0.12;
  for (var i = 0; i < contours.length; i++) {
    final a = cv.contourArea(contours[i]);
    if (a > bestA) {
      bestA = a;
      best = i;
    }
  }
  // 화면을 거의 다 채운 덩어리는 종이 윤곽으로 보기 어렵다
  if (best < 0 || bestA > gw * gh * 0.97) return (null, sig);
  final hull = cv.VecPoint.fromMat(cv.convexHull(contours[best]));
  final q = _quadOf(hull);
  // 사각형다움 확인 (볼록 껍질 넓이 대비 사각형 넓이)
  final hullA = cv.contourArea(hull);
  final qa = (((q[1] - q[0]).dx * (q[3] - q[0]).dy - (q[1] - q[0]).dy * (q[3] - q[0]).dx).abs() +
          ((q[3] - q[2]).dx * (q[1] - q[2]).dy - (q[3] - q[2]).dy * (q[1] - q[2]).dx).abs()) /
      2;
  if (qa < hullA * 0.8) return (null, sig);
  return ([for (final p in q) Offset(p.dx / gw, p.dy / gh)], sig);
}

// ───────────────────────── 화질 개선: 빛 반사·기울기·선명도·긴 이미지 ─────────────────────────

/// 빛 반사(번쩍이는 하이라이트)를 찾아 주변 종이로 메운다. (결과, 반사가 차지한 비율 0~1)
(cv.Mat, double) _inpaintGlare(cv.Mat img) {
  final w = img.cols, h = img.rows;
  final s = math.min(1.0, 1000 / math.max(w, h));
  final small = s < 1
      ? cv.resize(img, ((w * s).round(), (h * s).round()), interpolation: cv.INTER_AREA)
      : img;
  final sw = small.cols, sh = small.rows, sn = sw * sh;
  final gray = cv.cvtColor(small, cv.COLOR_BGR2GRAY);
  final gd = gray.data;

  // 종이 밝기: 전체의 60번째 백분위. 이보다 확 밝고 거의 하얀 곳을 반사로 본다
  final hist = List<int>.filled(256, 0);
  for (var i = 0; i < sn; i++) {
    hist[gd[i]]++;
  }
  var acc = 0, paper = 200;
  for (var v = 0; v < 256; v++) {
    acc += hist[v];
    if (acc >= sn * 0.6) {
      paper = v;
      break;
    }
  }
  final thr = math.max(paper + 28, 232);
  if (thr >= 255) return (img, 0); // 종이 자체가 이미 하얗다: 구분할 수 없다

  // 색이 거의 없는(하얀) 곳만: 색 있는 밝은 그림은 지우지 않는다
  final hsv = cv.cvtColor(small, cv.COLOR_BGR2HSV).data;
  final m = Uint8List(sn);
  for (var i = 0; i < sn; i++) {
    if (gd[i] >= thr && hsv[i * 3 + 1] < 60) m[i] = 255;
  }
  var mask = cv.Mat.fromList(sh, sw, cv.MatType.CV_8UC1, m);
  mask = cv.morphologyEx(mask, cv.MORPH_OPEN, cv.getStructuringElement(cv.MORPH_ELLIPSE, (5, 5)));

  // 작은 점(잡티)은 반사가 아니다
  final labels = cv.Mat.empty(), stats = cv.Mat.empty(), cents = cv.Mat.empty();
  final cnt = cv.connectedComponentsWithStats(mask, labels, stats, cents, 8, cv.MatType.CV_32S, -1);
  final keep = List<bool>.filled(cnt, false);
  var any = false;
  for (var i = 1; i < cnt; i++) {
    final area = stats.at<int>(i, 4);
    // 너무 작은 것(잡티)과 페이지 절반 넘게 차지하는 것(그냥 하얀 종이)은 제외
    if (area > sn * 0.0006 && area < sn * 0.5) {
      keep[i] = true;
      any = true;
    }
  }
  if (!any) return (img, 0);

  final lab = Uint8List.fromList(labels.data).buffer.asInt32List();
  final mm = Uint8List(sn);
  var covered = 0;
  for (var i = 0; i < sn; i++) {
    if (keep[lab[i]]) {
      mm[i] = 255;
      covered++;
    }
  }
  final glare = cv.dilate(cv.Mat.fromList(sh, sw, cv.MatType.CV_8UC1, mm),
      cv.getStructuringElement(cv.MORPH_ELLIPSE, (13, 13)));

  // 반사 자리를 주변 종이 색으로 메운다: 반사가 아닌 곳의 색만 넓게 번지게 한 값 (정규화 흐림).
  // (OpenCV photo 모듈의 inpaint는 이 앱에 포함돼 있지 않다)
  final validF = cv.bitwiseNOT(glare).convertTo(cv.MatType.CV_32FC1, alpha: 1 / 255);
  final k = math.max(31, (math.min(sw, sh) / 5).round() | 1);
  const eps = 0.02; // 주변에 쓸 색이 거의 없으면 페이지 전체 종이색 쪽으로
  final paperC = small.mean(mask: cv.bitwiseNOT(glare));
  final paperV = [paperC.val1, paperC.val2, paperC.val3];
  final den = cv.addWeighted(cv.blur(validF, (k, k)), 1, validF, 0, eps);
  final chs = cv.split(small);
  final fillCh = <cv.Mat>[];
  for (var c = 0; c < 3; c++) {
    final num = cv.blur(cv.multiply(chs[c].convertTo(cv.MatType.CV_32FC1), validF), (k, k));
    fillCh.add(cv.divide(cv.addWeighted(num, 1, num, 0, paperV[c] * eps), den).convertTo(cv.MatType.CV_8UC1));
  }
  final filled = cv.merge(cv.VecMat.fromList(fillCh));

  // 원래 크기로 키워 반사 자리에만 덮어쓴다. 글씨(주변 종이보다 훨씬 어두운 점)는 그대로 둔다.
  final up = s < 1 ? cv.resize(filled, (w, h), interpolation: cv.INTER_CUBIC) : filled;
  final um = s < 1 ? cv.resize(glare, (w, h), interpolation: cv.INTER_NEAREST) : glare;
  final id = Uint8List.fromList(img.data), ud = up.data, md = um.data;
  for (var i = 0; i < w * h; i++) {
    if (md[i] == 0) continue;
    final o = id[i * 3] + id[i * 3 + 1] + id[i * 3 + 2], f = ud[i * 3] + ud[i * 3 + 1] + ud[i * 3 + 2];
    if (o + 75 < f) continue; // 채울 색보다 한참 어두우면 글씨다
    id[i * 3] = ud[i * 3];
    id[i * 3 + 1] = ud[i * 3 + 1];
    id[i * 3 + 2] = ud[i * 3 + 2];
  }
  return (cv.Mat.fromList(h, w, cv.MatType.CV_8UC3, id), covered / sn);
}

/// isolate에서 실행된다: 빛 반사 제거. (결과 JPG, 반사가 차지한 비율 — 0이면 반사를 못 찾은 것)
Future<(Uint8List, double)> glarePage(Uint8List flat) async {
  final img = cv.imdecode(flat, cv.IMREAD_COLOR);
  final (out, ratio) = _inpaintGlare(img);
  return ratio == 0 ? (flat, 0.0) : (_encode(out), ratio);
}

/// isolate에서 실행된다: 글줄이 수평이 되도록 미세한 기울기를 바로잡는다.
/// (결과 JPG, 돌린 각도 — 0이면 손대지 않음)
Future<(Uint8List, double)> deskewPage(Uint8List flat) async {
  var img = cv.imdecode(flat, cv.IMREAD_COLOR);
  final w = img.cols, h = img.rows;
  final s = math.min(1.0, 700 / math.max(w, h));
  final small = s < 1 ? cv.resize(img, ((w * s).round(), (h * s).round()), interpolation: cv.INTER_AREA) : img;
  final gray = cv.gaussianBlur(cv.cvtColor(small, cv.COLOR_BGR2GRAY), (3, 3), 0);
  var (_, ink) = cv.threshold(gray, 0, 255, cv.THRESH_BINARY_INV + cv.THRESH_OTSU);
  // 글자를 가로로 이어 글줄 덩어리로
  ink = cv.dilate(ink, cv.getStructuringElement(cv.MORPH_RECT, (15, 1)));
  final sw = ink.cols, sh = ink.rows;
  final center = cv.Point2f(sw / 2, sh / 2);

  // 각도에 따라 글줄 덩어리의 가로 합이 얼마나 뚜렷한지 (줄이 수평일수록 커진다)
  double score(double angle) {
    final r = cv.warpAffine(ink, cv.getRotationMatrix2D(center, angle, 1), (sw, sh));
    final d = r.data;
    var sum = 0.0;
    for (var y = 0; y < sh; y++) {
      var row = 0;
      for (var x = 0; x < sw; x++) {
        if (d[y * sw + x] > 0) row++;
      }
      sum += row.toDouble() * row;
    }
    return sum;
  }

  final base = score(0);
  if (base == 0) return (flat, 0.0);
  var best = 0.0, bestScore = base;
  for (var a = -6.0; a <= 6.0; a += 0.5) {
    final sc = score(a);
    if (sc > bestScore) (best, bestScore) = (a, sc);
  }
  for (var a = best - 0.4; a <= best + 0.4; a += 0.1) {
    final sc = score(a);
    if (sc > bestScore) (best, bestScore) = (a, sc);
  }
  // 거의 수평이거나 개선이 뚜렷하지 않으면 그대로 (그림만 있는 페이지 등)
  if (best.abs() < 0.3 || bestScore < base * 1.03) return (flat, 0.0);

  final m = cv.getRotationMatrix2D(cv.Point2f(w / 2, h / 2), best, 1);
  img = cv.warpAffine(img, m, (w, h), flags: cv.INTER_CUBIC, borderMode: cv.BORDER_REPLICATE);
  return (_encode(img), best);
}

/// isolate에서 실행된다: 초점이 맞았는지 (라플라시안 분산, 클수록 선명). 글씨가 거의 없는 빈 페이지면 -1.
Future<double> sharpness(Uint8List jpg) async {
  var g = cv.imdecode(jpg, cv.IMREAD_GRAYSCALE);
  final s = 800 / math.max(g.cols, g.rows);
  if (s < 1) g = cv.resize(g, ((g.cols * s).round(), (g.rows * s).round()), interpolation: cv.INTER_AREA);
  final (mean, std) = cv.meanStdDev(g);
  if (std.val1 < 20 || mean.val1 < 1) return -1; // 빈 페이지
  final lap = cv.laplacian(g, cv.MatType.CV_64F);
  final (_, sd) = cv.meanStdDev(lap);
  return sd.val1 * sd.val1;
}

/// isolate에서 실행된다: 페이지 사진들을 세로로 이어 붙여 긴 사진 한 장으로. (JPG 목록, JPG 화질)
Future<Uint8List> stitchLong((List<Uint8List>, int) args) async {
  final (jpgs, quality) = args;
  if (jpgs.isEmpty) return Uint8List(0);
  // 가로 폭을 맞춘다. 사진이 너무 길어지지 않게 (JPG 한계 65535px) 전체 높이를 3만 픽셀 안으로
  final ratios = <double>[
    for (final j in jpgs)
      () {
        final r = cv.imdecode(j, cv.IMREAD_REDUCED_COLOR_8);
        return r.rows / r.cols;
      }(),
  ];
  final sum = ratios.fold<double>(0, (a, b) => a + b);
  final width = math.max(100, math.min(1200, (30000 / sum).floor()));
  final heights = [for (final r in ratios) math.max(1, (width * r).round())];
  final buf = Uint8List(heights.fold<int>(0, (a, b) => a + b) * width * 3);
  var off = 0;
  for (var i = 0; i < jpgs.length; i++) {
    final m = cv.resize(cv.imdecode(jpgs[i], cv.IMREAD_COLOR), (width, heights[i]), interpolation: cv.INTER_AREA);
    final d = m.data;
    buf.setRange(off, off + d.length, d);
    off += d.length;
  }
  final out = cv.Mat.fromList(heights.fold<int>(0, (a, b) => a + b), width, cv.MatType.CV_8UC3, buf);
  return cv.imencode('.jpg', out, params: cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, quality])).$2;
}

/// 종이 색(Lab): 사각형 안쪽(가운데 60%)에서 밝은 쪽 절반의 중앙값.
List<double>? _paperLab(_Grad g, List<Offset> q) {
  final center = q.reduce((a, b) => a + b) / 4;
  final px = <List<double>>[];
  for (var i = 0; i <= 20; i++) {
    for (var j = 0; j <= 20; j++) {
      final top = Offset.lerp(q[0], q[1], i / 20)!, bot = Offset.lerp(q[3], q[2], i / 20)!;
      final p = center + (Offset.lerp(top, bot, j / 20)! - center) * 0.6;
      final x = p.dx.round(), y = p.dy.round();
      if (x < 0 || y < 0 || x >= g.w || y >= g.h) continue;
      final k = (y * g.w + x) * 3;
      px.add([g.lab[k].toDouble(), g.lab[k + 1].toDouble(), g.lab[k + 2].toDouble()]);
    }
  }
  if (px.length < 20) return null;
  px.sort((a, b) => a[0].compareTo(b[0]));
  final bright = px.sublist(px.length ~/ 2);
  double med(int c) => (bright.map((e) => e[c]).toList()..sort())[bright.length ~/ 2];
  return [med(0), med(1), med(2)];
}

/// Lab 색차. 밝기 차는 그림자 때문에 절반만 반영한다.
double _labDist(List<double> a, List<double> b) {
  final dl = (a[0] - b[0]) * 0.5, da = a[1] - b[1], db = a[2] - b[2];
  return math.sqrt(dl * dl + da * da + db * db);
}

/// isolate에서 실행된다: 변 위의 점들을 가까운 실제 종이 경계에 붙인다 (포토샵 자석 올가미처럼).
/// (원본 JPG, 네 모서리 [좌상·우상·우하·좌하], 변 번호 [0=위 1=오른쪽 2=아래 3=왼쪽], 변 위의 점들)
/// → 붙은 점들. 확실하지 않으면 그대로 둔다.
///
/// 종이와 바닥의 경계는 밝기보다 '색'이 더 뚜렷할 때가 많아 Lab 색차로 찾는다.
/// 본문 글자 줄·접힌 선은 경계 뒤에 종이가 다시 나오므로 걸러내고(경계 뒤가 계속 다른 색이어야 함),
/// 남은 경계 중 가장 바깥쪽의 뚜렷한 것을 고른다. 마지막으로 점들이 한 직선(기울기 허용)에 놓이도록
/// RANSAC으로 튄 점을 버린다.
Future<List<Offset>> snapEdgePoints((Uint8List, List<Offset>, int, List<Offset>) args) async {
  final (jpg, quad, edge, pts) = args;
  if (pts.isEmpty) return pts;
  final img = cv.imdecode(jpg, cv.IMREAD_COLOR);
  if (img.isEmpty) return pts;
  final g = _Grad(img, 1.0);
  final q = [for (final p in quad) p * g.s];
  final center = q.reduce((a, b) => a + b) / 4;
  final diag = ((q[2] - q[0]).distance + (q[3] - q[1]).distance) / 2;
  final a = q[edge], b = q[(edge + 1) % 4];
  final d = b - a, len = d.distance;
  if (len < 10) return pts;
  final tan = d / len;
  // 바깥쪽(종이에서 멀어지는 쪽)을 가리키는 법선
  var n = Offset(-tan.dy, tan.dx);
  final toCenter = center - (a + b) / 2;
  if (toCenter.dx * n.dx + toCenter.dy * n.dy > 0) n = -n;
  final band = math.max(10, (diag * 0.07).round()); // 이 범위 안의 경계만 붙는다

  final paper = _paperLab(g, q);
  if (paper == null) return pts;

  List<double> labAt(Offset p) {
    final x = p.dx.round(), y = p.dy.round();
    if (x < 0 || y < 0 || x >= g.w || y >= g.h) return [0, 128, 128];
    final k = (y * g.w + x) * 3;
    return [g.lab[k].toDouble(), g.lab[k + 1].toDouble(), g.lab[k + 2].toDouble()];
  }

  List<double> meanOf(List<List<double>> prof, int from, int to) {
    final m = [0.0, 0.0, 0.0];
    for (var i = from; i < to; i++) {
      for (var c = 0; c < 3; c++) {
        m[c] += prof[i][c];
      }
    }
    return [for (final v in m) v / (to - from)];
  }

  // 점마다 바깥쪽(+)으로 갈수록 종이 색에서 멀어지는 경계 후보를 찾는다
  final offs = <double?>[];
  for (final p0 in pts) {
    final p = p0 * g.s;
    // 변과 나란한 -10·0·+10 지점의 평균 (잡티·글자 한 획에 덜 흔들리게)
    final prof = <List<double>>[];
    for (var j = -band - 10; j <= band + 10; j++) {
      final acc = [0.0, 0.0, 0.0];
      for (final s in const [-10.0, 0.0, 10.0]) {
        final l = labAt(p + n * j.toDouble() + tan * s);
        for (var c = 0; c < 3; c++) {
          acc[c] += l[c] / 3;
        }
      }
      prof.add(acc);
    }
    final m = prof.length;
    final cands = <(int, double)>[]; // (오프셋, 색차)
    for (var i = 10; i < m - 10; i++) {
      final inside = meanOf(prof, i - 9, i - 1), outside = meanOf(prof, i + 2, i + 10);
      final s = _labDist(inside, outside);
      if (s < 7 || _labDist(inside, paper) > 22) continue; // 색차가 작거나, 안쪽이 종이 같지 않다
      // 경계 뒤가 계속 다른 색이어야 한다 (뒤에 종이가 다시 나오면 글자 줄·접힌 선)
      var far = 0, total = 0;
      for (var k = i + 3; k < math.min(m, i + 28); k++) {
        total++;
        if (_labDist(prof[k], inside) >= 0.5 * s) far++;
      }
      if (total == 0 || far / total < 0.8) continue;
      cands.add((i - band - 10, s));
    }
    final loc = [
      for (final (o, s) in cands)
        if (cands.every((c) => (c.$1 - o).abs() > 6 || s >= c.$2)) (o, s),
    ];
    if (loc.isEmpty) {
      offs.add(null);
      continue;
    }
    final smax = loc.map((c) => c.$2).reduce(math.max);
    // 뚜렷한 경계 중 가장 바깥쪽 (글자 줄은 종이 안쪽에 있다)
    offs.add(loc.where((c) => c.$2 >= 0.45 * smax).map((c) => c.$1).reduce(math.max).toDouble());
  }

  final nPts = pts.length;
  final xs = <double>[], vs = <double>[];
  for (var i = 0; i < nPts; i++) {
    final o = offs[i];
    if (o != null) {
      xs.add(nPts == 1 ? 0.5 : i / (nPts - 1));
      vs.add(o);
    }
  }
  if (xs.length < nPts * 0.6) return pts;

  // 점들을 한 줄로 모으는 모델을 고른다. 튄 점(글자 줄 등)은 RANSAC으로 버린다.
  double Function(double)? fit;

  // 1) 곡선(이차): 점이 4개 이상이고 거의 모두(4/5)가 6px 안에서 한 포물선에 놓이며, 그 휨이
  //    종이 변이 휠 수 있는 한계(변 길이의 8%) 안일 때만 쓴다 (휜 변)
  final tolQ = math.max(5.0, band * 0.06);
  if (xs.length >= 4) {
    var bestIn = <int>[];
    List<double>? bestC;
    for (var i = 0; i < xs.length; i++) {
      for (var j = i + 1; j < xs.length; j++) {
        for (var k = j + 1; k < xs.length; k++) {
          final x1 = xs[i], x2 = xs[j], x3 = xs[k];
          final d1 = (x1 - x2) * (x1 - x3), d2 = (x2 - x1) * (x2 - x3), d3 = (x3 - x1) * (x3 - x2);
          final c = [
            vs[i] / d1 + vs[j] / d2 + vs[k] / d3,
            -(vs[i] * (x2 + x3) / d1 + vs[j] * (x1 + x3) / d2 + vs[k] * (x1 + x2) / d3),
            vs[i] * x2 * x3 / d1 + vs[j] * x1 * x3 / d2 + vs[k] * x1 * x2 / d3,
          ];
          double v(double x) => (c[0] * x + c[1]) * x + c[2];
          if ((v(0.5) - (v(0) + v(1)) / 2).abs() > 0.08 * len) continue;
          final inl = [
            for (var t = 0; t < xs.length; t++)
              if ((vs[t] - v(xs[t])).abs() <= tolQ) t,
          ];
          if (inl.length > bestIn.length) {
            bestIn = inl;
            bestC = c;
          }
        }
      }
    }
    if (bestC != null && bestIn.length >= math.max(4, (nPts * 0.8).ceil())) {
      // 맞는 점들로 최소제곱 이차식을 다시 맞춘다 (정규방정식 3×3)
      final m = List.generate(3, (_) => List<double>.filled(4, 0));
      for (final i in bestIn) {
        final x = xs[i], row = [x * x, x, 1.0];
        for (var r = 0; r < 3; r++) {
          for (var c2 = 0; c2 < 3; c2++) {
            m[r][c2] += row[r] * row[c2];
          }
          m[r][3] += row[r] * vs[i];
        }
      }
      var ok = true;
      for (var col = 0; col < 3 && ok; col++) {
        var piv = col;
        for (var r = col + 1; r < 3; r++) {
          if (m[r][col].abs() > m[piv][col].abs()) piv = r;
        }
        if (m[piv][col].abs() < 1e-9) {
          ok = false;
          break;
        }
        final tmp = m[col];
        m[col] = m[piv];
        m[piv] = tmp;
        for (var r = 0; r < 3; r++) {
          if (r == col) continue;
          final f = m[r][col] / m[col][col];
          for (var c2 = col; c2 < 4; c2++) {
            m[r][c2] -= f * m[col][c2];
          }
        }
      }
      if (ok) {
        final c = [m[0][3] / m[0][0], m[1][3] / m[1][1], m[2][3] / m[2][2]];
        fit = (x) => (c[0] * x + c[1]) * x + c[2];
      }
    }
  }

  // 2) 직선(기울기 허용, 점이 3개 이하면 상수): 가장 많은 점이 맞는 것
  if (fit == null) {
    final tol = math.max(7.0, band * 0.12);
    final k2 = xs.length >= 4;
    var bestIn = <int>[];
    for (var i = 0; i < xs.length; i++) {
      for (var j = k2 ? i + 1 : i; j < (k2 ? xs.length : i + 1); j++) {
        final slope = k2 ? (vs[j] - vs[i]) / (xs[j] - xs[i]) : 0.0;
        final inl = [
          for (var t = 0; t < xs.length; t++)
            if ((vs[t] - (vs[i] + slope * (xs[t] - xs[i]))).abs() <= tol) t,
        ];
        if (inl.length > bestIn.length) bestIn = inl;
      }
    }
    if (bestIn.length < math.max(2, (nPts * 0.5).ceil())) return pts; // 일관된 경계가 없으면 손대지 않는다
    if (k2 && bestIn.length >= 3) {
      final mx = bestIn.map((i) => xs[i]).reduce((a, b) => a + b) / bestIn.length;
      final my = bestIn.map((i) => vs[i]).reduce((a, b) => a + b) / bestIn.length;
      var sxy = 0.0, sxx = 0.0;
      for (final i in bestIn) {
        sxy += (xs[i] - mx) * (vs[i] - my);
        sxx += (xs[i] - mx) * (xs[i] - mx);
      }
      final slope = sxx == 0 ? 0.0 : sxy / sxx;
      final icpt = my - slope * mx;
      fit = (x) => icpt + slope * x;
    } else {
      final sorted = [for (final i in bestIn) vs[i]]..sort();
      final med = sorted[sorted.length ~/ 2];
      fit = (x) => med;
    }
  }

  final f = fit;
  return [
    for (var i = 0; i < nPts; i++) pts[i] + n * (f(nPts == 1 ? 0.5 : i / (nPts - 1)) / g.s),
  ];
}

// ───────────────────────── 배경 제거 · 영역 자르기 ─────────────────────────

cv.Mat _rotQ(cv.Mat m, int turns) {
  final r = turns % 4;
  return r == 0
      ? m
      : cv.rotate(m, const [0, cv.ROTATE_90_CLOCKWISE, cv.ROTATE_180, cv.ROTATE_90_COUNTERCLOCKWISE][r]);
}

/// isolate에서 실행된다: 배경 제거 준비 — 인식용으로 줄인 사진. (JPG, 너비, 높이, 원본 너비, 원본 높이)
Future<(Uint8List, int, int, int, int)> prepSegment(Uint8List flat) async {
  var img = cv.imdecode(flat, cv.IMREAD_COLOR);
  final fw = img.cols, fh = img.rows;
  final s = math.min(1.0, 1024 / math.max(fw, fh));
  if (s < 1) img = cv.resize(img, ((fw * s).round(), (fh * s).round()), interpolation: cv.INTER_AREA);
  return (_encode(img), img.cols, img.rows, fw, fh);
}

/// isolate에서 실행된다: 대상 확신도(0~1, 줄인 사진 크기)를 원본 크기의 마스크(PNG, 흰색=남김)로.
Future<Uint8List> buildCutMask((List<double>, int, int, int, int) args) async {
  final (conf, w, h, fw, fh) = args;
  final bytes = Uint8List(w * h);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = (conf[i].clamp(0.0, 1.0) * 255).round();
  }
  var m = cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, bytes);
  if (w != fw || h != fh) m = cv.resize(m, (fw, fh), interpolation: cv.INTER_CUBIC);
  m = cv.gaussianBlur(m, (5, 5), 0);
  // 경계 대비를 올린다: 확신도 35% 이하는 배경, 65% 이상은 대상, 그 사이는 부드럽게
  m = m.convertTo(cv.MatType.CV_8UC1, alpha: 255 / 76.5, beta: -89.25 * 255 / 76.5);
  return cv.imencode('.png', m).$2;
}

/// isolate에서 실행된다: 마스크 밖(배경)을 흰색으로 채운다. 마스크는 편 이미지 방향이라 [turns]만큼 같이 돌린다.
Future<Uint8List> applyCut((Uint8List, Uint8List, int) args) async {
  final (jpg, maskPng, turns) = args;
  final img = cv.imdecode(jpg, cv.IMREAD_COLOR);
  var m = _rotQ(cv.imdecode(maskPng, cv.IMREAD_GRAYSCALE), turns);
  final w = img.cols, h = img.rows;
  if (m.cols != w || m.rows != h) m = cv.resize(m, (w, h), interpolation: cv.INTER_LINEAR);
  final id = Uint8List.fromList(img.data), md = m.data;
  for (var i = 0; i < w * h; i++) {
    final a = md[i];
    if (a == 255) continue;
    final inv = 255 - a;
    for (var c = 0; c < 3; c++) {
      id[i * 3 + c] = (id[i * 3 + c] * a + 255 * inv + 127) ~/ 255;
    }
  }
  return _encode(cv.Mat.fromList(h, w, cv.MatType.CV_8UC3, id));
}

/// isolate에서 실행된다: 배경이 투명한 PNG. (최종 JPG, 마스크 PNG, 마스크를 돌릴 90도 수, 긴 변 최대 픽셀)
Future<Uint8List> cutoutPng((Uint8List, Uint8List, int, int?) args) async {
  final (jpg, maskPng, turns, maxSide) = args;
  var img = cv.imdecode(jpg, cv.IMREAD_COLOR);
  var m = _rotQ(cv.imdecode(maskPng, cv.IMREAD_GRAYSCALE), turns);
  if (m.cols != img.cols || m.rows != img.rows) m = cv.resize(m, (img.cols, img.rows), interpolation: cv.INTER_LINEAR);
  // 이미지는 이미 흰 바탕과 섞여 있다(applyCut). 반투명 경계 픽셀의 원래 색을 되돌려 흰 띠를 없앤다.
  final id = Uint8List.fromList(img.data), md = m.data;
  for (var i = 0; i < img.cols * img.rows; i++) {
    final a = md[i];
    if (a == 0 || a == 255) continue;
    for (var c = 0; c < 3; c++) {
      id[i * 3 + c] = (((id[i * 3 + c] - 255 + a) * 255) ~/ a).clamp(0, 255);
    }
  }
  img = cv.Mat.fromList(img.rows, img.cols, cv.MatType.CV_8UC3, id);
  if (maxSide != null) {
    final s = maxSide / math.max(img.cols, img.rows);
    if (s < 1) {
      final size = ((img.cols * s).round(), (img.rows * s).round());
      img = cv.resize(img, size, interpolation: cv.INTER_AREA);
      m = cv.resize(m, size, interpolation: cv.INTER_AREA);
    }
  }
  final ch = cv.split(img);
  return cv.imencode('.png', cv.merge(cv.VecMat.fromList([ch[0], ch[1], ch[2], m]))).$2;
}

/// isolate에서 실행된다: 기울기 보정으로 이미지를 돌린 만큼 마스크(PNG)도 같이 돌린다.
Future<Uint8List> rotateMask((Uint8List, double) args) async {
  final (maskPng, angle) = args;
  final m = cv.imdecode(maskPng, cv.IMREAD_GRAYSCALE);
  final r = cv.warpAffine(m, cv.getRotationMatrix2D(cv.Point2f(m.cols / 2, m.rows / 2), angle, 1), (m.cols, m.rows),
      borderMode: cv.BORDER_REPLICATE);
  return cv.imencode('.png', r).$2;
}

/// isolate에서 실행된다: 편 이미지를 중심 기준 [angle]도 돌린다 (양수는 시계 반대 방향, 같은 크기, 모서리는 주변 색으로).
/// 기울기 보정(deskewPage)과 같은 변환이라 주석·마스크도 같은 각도로 돌리면 된다. 수동 회전에 쓴다.
Future<Uint8List> rotateFlat((Uint8List, double) args) async {
  final (flat, angle) = args;
  final img = cv.imdecode(flat, cv.IMREAD_COLOR);
  final m = cv.getRotationMatrix2D(cv.Point2f(img.cols / 2, img.rows / 2), angle, 1);
  return _encode(cv.warpAffine(img, m, (img.cols, img.rows), flags: cv.INTER_CUBIC, borderMode: cv.BORDER_REPLICATE));
}

/// isolate에서 실행된다: 사진(또는 마스크 PNG)에서 사각형 영역만 잘라낸다.
/// (데이터, [왼쪽, 위, 오른쪽, 아래] 0~1 비율, 마스크인지)
Future<Uint8List> cropNorm((Uint8List, List<double>, bool) args) async {
  final (data, r, isMask) = args;
  final img = cv.imdecode(data, isMask ? cv.IMREAD_GRAYSCALE : cv.IMREAD_COLOR);
  final x0 = (r[0] * img.cols).round().clamp(0, img.cols - 1);
  final y0 = (r[1] * img.rows).round().clamp(0, img.rows - 1);
  final x1 = (r[2] * img.cols).round().clamp(x0 + 1, img.cols);
  final y1 = (r[3] * img.rows).round().clamp(y0 + 1, img.rows);
  final c = img.region(cv.Rect(x0, y0, x1 - x0, y1 - y0)).clone();
  return isMask ? cv.imencode('.png', c).$2 : _encode(c);
}

/// 모자이크 블록 한 변(픽셀): 영역의 짧은 변 x 세기 단계 비율, 최소 12. 영역보다 크지 않게. (계산은 edit_calc.dart)
int mosaicBlock(int w, int h, [int level = kMosaicDefaultLevel]) => mosaicBlockSize(w, h, level);

/// isolate에서 실행된다: 사진에서 사각형 영역들만 모자이크한다. 영역 밖 픽셀은 바뀌지 않는다.
/// (데이터, 영역들 [왼쪽, 위, 오른쪽, 아래] 0~1 비율, 세기 단계 1~5, 흐리게 하기).
/// 블록 방식은 영역을 축소(INTER_AREA, 블록 평균)했다가 확대(INTER_NEAREST)하고, 흐리게는 같은 크기의 가우시안 흐림을 쓴다.
Future<Uint8List> mosaicNorm((Uint8List, List<List<double>>, int, bool) args) async {
  final (data, boxes, level, blur) = args;
  final img = cv.imdecode(data, cv.IMREAD_COLOR);
  for (final r in boxes) {
    final x0 = (r[0] * img.cols).round().clamp(0, img.cols - 1);
    final y0 = (r[1] * img.rows).round().clamp(0, img.rows - 1);
    final x1 = (r[2] * img.cols).round().clamp(x0 + 1, img.cols);
    final y1 = (r[3] * img.rows).round().clamp(y0 + 1, img.rows);
    final w = x1 - x0, h = y1 - y0;
    final b = mosaicBlock(w, h, level);
    final roi = img.region(cv.Rect(x0, y0, w, h));
    if (blur) {
      final k = (b | 1); // 홀수 크기
      cv.gaussianBlur(roi, (k, k), 0, borderType: cv.BORDER_REPLICATE | cv.BORDER_ISOLATED).copyTo(roi);
      continue;
    }
    final small = cv.resize(roi, ((w / b).ceil(), (h / b).ceil()), interpolation: cv.INTER_AREA);
    final big = cv.resize(small, (w, h), interpolation: cv.INTER_NEAREST);
    big.copyTo(roi);
  }
  return _encode(img);
}

/// isolate에서 실행된다: AI 모델을 쓸 수 없을 때의 배경 제거(OpenCV GrabCut). 사진 가장자리 4%는 배경으로 보고,
/// 그 안쪽에서 대상을 찾는다. 배경이 단순할수록 잘 된다. 결과는 [buildCutMask]와 같은 마스크(PNG).
Future<Uint8List> grabCutMask(Uint8List flat) async {
  final img = cv.imdecode(flat, cv.IMREAD_COLOR);
  final fw = img.cols, fh = img.rows;
  final s = math.min(1.0, 640 / math.max(fw, fh));
  final small = s < 1 ? cv.resize(img, ((fw * s).round(), (fh * s).round()), interpolation: cv.INTER_AREA) : img;
  final sw = small.cols, sh = small.rows;
  final mask = cv.Mat.zeros(sh, sw, cv.MatType.CV_8UC1);
  final bgd = cv.Mat.zeros(1, 65, cv.MatType.CV_64FC1), fgd = cv.Mat.zeros(1, 65, cv.MatType.CV_64FC1);
  final rect = cv.Rect((sw * 0.04).round(), (sh * 0.04).round(), (sw * 0.92).round(), (sh * 0.92).round());
  cv.grabCut(small, mask, rect, bgd, fgd, 5, mode: cv.GC_INIT_WITH_RECT);
  // 대상(1) 또는 대상일 듯(3)만 남긴다
  final md = mask.data;
  var fg = Uint8List(sw * sh);
  for (var i = 0; i < fg.length; i++) {
    if (md[i] == 1 || md[i] == 3) fg[i] = 255;
  }
  var m = cv.Mat.fromList(sh, sw, cv.MatType.CV_8UC1, fg);
  // 가장 큰 덩어리만 남기고 구멍을 메운다
  final labels = cv.Mat.empty(), stats = cv.Mat.empty(), cents = cv.Mat.empty();
  final cnt = cv.connectedComponentsWithStats(m, labels, stats, cents, 8, cv.MatType.CV_32S, -1);
  if (cnt > 1) {
    var best = 1, bestArea = 0;
    for (var i = 1; i < cnt; i++) {
      final a = stats.at<int>(i, 4);
      if (a > bestArea) {
        bestArea = a;
        best = i;
      }
    }
    final lab = Uint8List.fromList(labels.data).buffer.asInt32List();
    fg = Uint8List(sw * sh);
    for (var i = 0; i < fg.length; i++) {
      if (lab[i] == best) fg[i] = 255;
    }
    m = cv.Mat.fromList(sh, sw, cv.MatType.CV_8UC1, fg);
  }
  m = cv.morphologyEx(m, cv.MORPH_CLOSE, cv.getStructuringElement(cv.MORPH_RECT, (9, 9)));
  // 대상이 거의 없으면(3% 미만) 실패로 본다: 그대로 쓰면 페이지가 통째로 흰색이 된다
  if (cv.countNonZero(m) < sw * sh * 0.03) return Uint8List(0);
  if (s < 1) m = cv.resize(m, (fw, fh), interpolation: cv.INTER_CUBIC);
  m = cv.gaussianBlur(m, (5, 5), 0);
  return cv.imencode('.png', m).$2;
}

// ───────────────────────── 저장 용량 어림 ─────────────────────────

/// isolate에서 실행된다: 저장 용량 어림용. 페이지 한 장을 화질 단계마다 실제로 인코딩해 크기를 잰다.
/// (페이지 JPG, [(긴 변 최대 픽셀 또는 null, JPG 화질)]) → {orig, rows, cols, jpgN, pngN, longN} (바이트)
Future<Map<String, int>> probeSizes((Uint8List, List<(int?, int)>) args) async {
  final (jpg, qs) = args;
  final img = cv.imdecode(jpg, cv.IMREAD_COLOR);
  final out = <String, int>{'orig': jpg.length, 'rows': img.rows, 'cols': img.cols};

  int jpgLen(cv.Mat m, int q) =>
      cv.imencode('.jpg', m, params: cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, q])).$2.length;
  // PNG는 오래 걸려서, 원래 해상도 그대로의 작은 조각 3곳(세로 25·50·75%)만 인코딩해 픽셀당 바이트를 재고
  // 전체 크기로 늘린다 (사진을 줄여서 재면 잡음이 달라져 20%쯤 크게 나온다)
  int pngLen(cv.Mat m) {
    final cs = math.min(480, math.min(m.cols, m.rows));
    var total = 0;
    for (final f in const [0.25, 0.5, 0.75]) {
      final y0 = (m.rows * f - cs / 2).round().clamp(0, m.rows - cs);
      final x0 = ((m.cols - cs) / 2).round();
      total += cv.imencode('.png', m.region(cv.Rect(x0, y0, cs, cs)).clone()).$2.length;
    }
    return (total / (3 * cs * cs) * m.cols * m.rows).round();
  }

  for (var i = 0; i < qs.length; i++) {
    final (maxSide, q) = qs[i];
    var m = img;
    if (maxSide != null) {
      final s = maxSide / math.max(img.cols, img.rows);
      if (s < 1) m = cv.resize(img, ((img.cols * s).round(), (img.rows * s).round()), interpolation: cv.INTER_AREA);
    }
    // 고화질 JPG는 원본 JPG를 그대로 쓴다 (runSave와 같다)
    out['jpg$i'] = maxSide == null ? jpg.length : jpgLen(m, q);
    out['png$i'] = pngLen(m);
    // 긴 사진은 폭 1200으로 맞춰 이어 붙인다 (페이지 하나분)
    final lh = math.max(1, (1200 * img.rows / img.cols).round());
    out['long$i'] = jpgLen(cv.resize(img, (1200, lh), interpolation: cv.INTER_AREA), q);
  }
  return out;
}

// ───────────────────────── 워터마크·모니터 물결무늬(모아레) 지우기 ─────────────────────────
// 상수와 순서는 tools/verify_watermark_moire.py 와 같다. 바꾸면 양쪽을 같이 바꾼다.

const _wmFaint = 8; // 종이보다 이만큼 이상 어두워야 워터마크 후보
const _wmInk = 100; // 종이보다 이만큼 이상 어두우면 본문 글씨(보존)
const _wmMinRatio = 0.003; // 후보가 이보다 적으면 변화 없음

/// isolate에서 실행된다: 연한 회색·색 워터마크를 종이색으로 메운다. 진한 본문 글씨는 그대로 둔다.
/// (결과 JPG, 지운 비율 0~1 — 0이면 찾지 못한 것)
Future<(Uint8List, double)> removeWatermarkPage(Uint8List flat) async {
  final img = cv.imdecode(flat, cv.IMREAD_COLOR);
  final w = img.cols, h = img.rows;
  final s = math.min(1.0, 1000 / math.max(w, h));
  final small = s < 1
      ? cv.resize(img, ((w * s).round(), (h * s).round()), interpolation: cv.INTER_AREA)
      : img;
  final sw = small.cols, sh = small.rows, sn = sw * sh;
  final g = cv.gaussianBlur(cv.cvtColor(small, cv.COLOR_BGR2GRAY), (3, 3), 0);
  final gd = g.data;

  // 종이 밝기: 전체의 75번째 백분위 (워터마크가 넓어도 대부분은 종이)
  final hist = List<int>.filled(256, 0);
  for (var i = 0; i < sn; i++) {
    hist[gd[i]]++;
  }
  var acc = 0, paper = 200;
  for (var v = 0; v < 256; v++) {
    acc += hist[v];
    if (acc >= sn * 0.75) {
      paper = v;
      break;
    }
  }

  // 본문 글씨(종이보다 확 어두운 곳, 번짐 포함)는 보호
  final inkB = Uint8List(sn);
  for (var i = 0; i < sn; i++) {
    if (gd[i] < paper - _wmInk) inkB[i] = 255;
  }
  final ink = cv.dilate(cv.Mat.fromList(sh, sw, cv.MatType.CV_8UC1, inkB),
      cv.getStructuringElement(cv.MORPH_ELLIPSE, (5, 5)));
  final ind = Uint8List.fromList(ink.data);

  // 후보: 종이보다 조금 어둡지만 본문만큼은 아닌 곳
  final candB = Uint8List(sn);
  for (var i = 0; i < sn; i++) {
    if (gd[i] < paper - _wmFaint && ind[i] == 0) candB[i] = 255;
  }
  var cand = cv.morphologyEx(cv.Mat.fromList(sh, sw, cv.MatType.CV_8UC1, candB), cv.MORPH_OPEN,
      cv.getStructuringElement(cv.MORPH_ELLIPSE, (3, 3)));
  final covered = cv.countNonZero(cand);
  if (covered < sn * _wmMinRatio) return (flat, 0.0);
  cand = cv.dilate(cand, cv.getStructuringElement(cv.MORPH_ELLIPSE, (5, 5)));
  final cd = Uint8List.fromList(cand.data);
  for (var i = 0; i < sn; i++) {
    if (ind[i] > 0) cd[i] = 0;
  }
  final candM = cv.Mat.fromList(sh, sw, cv.MatType.CV_8UC1, cd);

  // 종이 자리: 후보도 글씨도 아닌 곳의 색을 넓게 번지게 한 값 (정규화 흐림)
  final validB = Uint8List(sn);
  var validN = 0;
  for (var i = 0; i < sn; i++) {
    if (cd[i] == 0 && ind[i] == 0) {
      validB[i] = 255;
      validN++;
    }
  }
  final validU8 = cv.Mat.fromList(sh, sw, cv.MatType.CV_8UC1, validB);
  final validF = validU8.convertTo(cv.MatType.CV_32FC1, alpha: 1 / 255);
  final k = math.max(31, (math.min(sw, sh) ~/ 8) | 1);
  const eps = 0.02;
  final paperV = [paper.toDouble(), paper.toDouble(), paper.toDouble()];
  if (validN > 0) {
    final pc = small.mean(mask: validU8);
    paperV[0] = pc.val1;
    paperV[1] = pc.val2;
    paperV[2] = pc.val3;
  }
  final den = cv.addWeighted(cv.blur(validF, (k, k)), 1, validF, 0, eps);
  final chs = cv.split(small);
  final fillCh = <cv.Mat>[];
  for (var c = 0; c < 3; c++) {
    final num = cv.blur(cv.multiply(chs[c].convertTo(cv.MatType.CV_32FC1), validF), (k, k));
    fillCh.add(cv.divide(cv.addWeighted(num, 1, num, 0, paperV[c] * eps), den).convertTo(cv.MatType.CV_8UC1));
  }
  final filled = cv.merge(cv.VecMat.fromList(fillCh));

  // 원래 크기로 키워 후보 자리에서, 채울 색이 더 밝을 때만 덮어쓴다 (본문이 어두워지는 일 없음)
  final up = s < 1 ? cv.resize(filled, (w, h), interpolation: cv.INTER_CUBIC) : filled;
  final um = s < 1 ? cv.resize(candM, (w, h), interpolation: cv.INTER_NEAREST) : candM;
  final id = Uint8List.fromList(img.data), ud = up.data, md = um.data;
  for (var i = 0; i < w * h; i++) {
    if (md[i] == 0) continue;
    for (var c = 0; c < 3; c++) {
      if (ud[i * 3 + c] > id[i * 3 + c]) id[i * 3 + c] = ud[i * 3 + c];
    }
  }
  return (_encode(cv.Mat.fromList(h, w, cv.MatType.CV_8UC3, id)), covered / sn);
}

const _moMaxSide = 1600;
const _moPeakT = 2.4; // 로그 스펙트럼이 주변 평균보다 이만큼 높고 11x11 안의 최대면 피크
const _moLMin = 8.0; // 피크의 로그 크기 하한 (잡음 무시)
const _moRMin = 0.02; // 이보다 낮은 주파수(글줄·글자 구조)는 건드리지 않음
const _moRMax = 0.4; // 이보다 높은 주파수(나이키스트 근처)는 보지 않음
const _moAxis = 2; // 축 근처 제외 폭(칸)
const _moMaxPeaks = 40; // 피크 덩어리가 이보다 많으면 무늬가 아니라 글자 구조로 본다
const _moNotch = 9; // 깎는 지름(칸)

/// 모아레 필터 마스크(원점이 모서리, 0~1). 규칙적인 무늬 피크가 없으면 null.
Float32List? _moireMask(cv.Mat g, int hh, int ww) {
  final gd = Uint8List.fromList(g.data).buffer.asFloat32List();
  final n = hh * ww;
  var mean = 0.0;
  for (var i = 0; i < n; i++) {
    mean += gd[i];
  }
  mean /= n;
  final wy = [for (var y = 0; y < hh; y++) 0.5 - 0.5 * math.cos(2 * math.pi * y / (hh - 1))];
  final wx = [for (var x = 0; x < ww; x++) 0.5 - 0.5 * math.cos(2 * math.pi * x / (ww - 1))];
  final win = Float32List(n);
  for (var y = 0; y < hh; y++) {
    for (var x = 0; x < ww; x++) {
      win[y * ww + x] = (gd[y * ww + x] - mean) * wy[y] * wx[x];
    }
  }
  final f = cv.dft(cv.Mat.fromList(hh, ww, cv.MatType.CV_32FC1, win), flags: cv.DFT_COMPLEX_OUTPUT);
  final parts = cv.split(f);
  final md = Uint8List.fromList(cv.magnitude(parts[0], parts[1]).data).buffer.asFloat32List();
  final cy = hh ~/ 2, cx = ww ~/ 2;
  // fftshift: 0주파수를 가운데로
  final lm = Float32List(n);
  for (var y = 0; y < hh; y++) {
    final sy = (y + cy) % hh;
    for (var x = 0; x < ww; x++) {
      lm[sy * ww + (x + cx) % ww] = math.log(1 + md[y * ww + x]);
    }
  }
  final lmM = cv.Mat.fromList(hh, ww, cv.MatType.CV_32FC1, lm);
  final bg = Uint8List.fromList(cv.blur(lmM, (31, 31)).data).buffer.asFloat32List();
  final dl = Uint8List.fromList(cv.dilate(lmM, cv.getStructuringElement(cv.MORPH_RECT, (11, 11))).data)
      .buffer
      .asFloat32List();
  final peaks = Uint8List(n);
  for (var y = 0; y < hh; y++) {
    final dy = y - cy;
    if (dy.abs() <= _moAxis || dy.abs() > _moRMax * hh) continue;
    for (var x = 0; x < ww; x++) {
      final dx = x - cx;
      if (dx.abs() <= _moAxis || dx.abs() > _moRMax * ww) continue;
      if (math.sqrt((dy / hh) * (dy / hh) + (dx / ww) * (dx / ww)) < _moRMin) continue;
      final i = y * ww + x;
      if (lm[i] - bg[i] > _moPeakT && lm[i] == dl[i] && lm[i] > _moLMin) peaks[i] = 255;
    }
  }
  final notch = cv.dilate(cv.Mat.fromList(hh, ww, cv.MatType.CV_8UC1, peaks),
      cv.getStructuringElement(cv.MORPH_ELLIPSE, (_moNotch, _moNotch)));
  final labels = cv.Mat.empty(), stats = cv.Mat.empty(), cents = cv.Mat.empty();
  final cnt = cv.connectedComponentsWithStats(notch, labels, stats, cents, 8, cv.MatType.CV_32S, -1) - 1;
  if (cnt <= 0 || cnt > _moMaxPeaks) return null;
  final nd = cv.gaussianBlur(notch, (5, 5), 0).data;
  // ifftshift: 가운데 0주파수를 다시 모서리로
  final out = Float32List(n);
  for (var y = 0; y < hh; y++) {
    final sy = (y + cy) % hh;
    for (var x = 0; x < ww; x++) {
      out[y * ww + x] = 1 - nd[sy * ww + (x + cx) % ww] / 255;
    }
  }
  return out;
}

/// isolate에서 실행된다: 화면을 찍은 사진의 규칙적인 물결무늬(모아레)를 주파수 영역에서 깎아 줄인다.
/// (결과 JPG, 평균 밝기 변화량 — 0이면 무늬를 못 찾은 것)
Future<(Uint8List, double)> removeMoirePage(Uint8List flat) async {
  final img = cv.imdecode(flat, cv.IMREAD_COLOR);
  final w = img.cols, h = img.rows;
  final s = math.min(1.0, _moMaxSide / math.max(w, h));
  final small = s < 1
      ? cv.resize(img, ((w * s).round(), (h * s).round()), interpolation: cv.INTER_AREA)
      : img;
  final sw = small.cols, sh = small.rows;
  final hh = cv.getOptimalDFTSize(sh), ww = cv.getOptimalDFTSize(sw);
  cv.Mat pad(cv.Mat m) => cv.copyMakeBorder(m, 0, hh - sh, 0, ww - sw, cv.BORDER_REFLECT);
  final gray = cv.cvtColor(small, cv.COLOR_BGR2GRAY).convertTo(cv.MatType.CV_32FC1);
  final mask = _moireMask(pad(gray), hh, ww);
  if (mask == null) return (flat, 0.0);
  final mm = cv.Mat.fromList(hh, ww, cv.MatType.CV_32FC1, mask);
  final m2 = cv.merge(cv.VecMat.fromList([mm, mm]));

  final chs = cv.split(small);
  final sd = small.data;
  final corr = Float32List(sw * sh * 3);
  var sum = 0.0;
  for (var c = 0; c < 3; c++) {
    final f = cv.dft(pad(chs[c].convertTo(cv.MatType.CV_32FC1)), flags: cv.DFT_COMPLEX_OUTPUT);
    final back = cv.idft(cv.multiply(f, m2), flags: cv.DFT_INVERSE | cv.DFT_SCALE | cv.DFT_REAL_OUTPUT);
    final bd = Uint8List.fromList(back.data).buffer.asFloat32List();
    for (var y = 0; y < sh; y++) {
      for (var x = 0; x < sw; x++) {
        final d = bd[y * ww + x] - sd[(y * sw + x) * 3 + c];
        corr[(y * sw + x) * 3 + c] = d;
        sum += d.abs();
      }
    }
  }
  final amount = sum / (sw * sh * 3);
  if (amount < 0.3) return (flat, 0.0);

  // 줄인 크기에서 구한 보정값을 원래 크기로 키워 더한다 (원래의 자세한 부분은 그대로)
  var cd = corr;
  if (s < 1) {
    final up = cv.resize(cv.Mat.fromList(sh, sw, cv.MatType.CV_32FC3, corr), (w, h),
        interpolation: cv.INTER_CUBIC);
    cd = Uint8List.fromList(up.data).buffer.asFloat32List();
  }
  final id = Uint8List.fromList(img.data);
  for (var i = 0; i < w * h * 3; i++) {
    id[i] = (id[i] + cd[i]).round().clamp(0, 255);
  }
  return (_encode(cv.Mat.fromList(h, w, cv.MatType.CV_8UC3, id)), amount);
}
