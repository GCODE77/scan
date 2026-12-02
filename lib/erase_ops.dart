import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

// 지우개·그림자 지우기 계산. photo 모듈(inpaint)이 없어서 직접 구현했다.
//
// 마스크: 이미지를 긴 변 [kMaskSide] 이하로 줄인 격자(gw x gh)의 0/255 바이트. 화면은 이 격자 위에 칠한다.
// 채우기: 마스크 밖 색만 보고 "밀고 당기기(push-pull)" 피라미드로 안쪽을 메운다 (정규화 흐림을 여러 해상도로).
//   - 내려갈 때: 값*가중치, 가중치를 pyrDown 으로 줄인다 (구멍이 작아질 때까지)
//   - 올라올 때: 그 층에 믿을 만한 색이 있으면 그것, 없으면 위 층에서 올라온 값
//   큰 영역도 가장자리 색에서 부드럽게 이어져 경계 자국이 덜 난다. 질감(종이 결)은 없는 매끈한 채움이다.

const int _relaxIters = 3;
const int _floodFixedRange = 1 << 16;
const int _floodMaskOnly = 1 << 17;

// ---------------------------------------------------------------- 순수 Dart: 마스크 그리기
//<pure-begin> (tool_tests/erase_test/sync.sh 가 이 구간만 따로 복사해 opencv 없이 시험한다)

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

//<pure-end>

// ---------------------------------------------------------------- 자석 선택

/// 눌러서 비슷한 색 영역 고르기. (fx, fy)는 이미지에 대한 0~1 위치, [tol]은 허용 오차 0~100.
/// 누른 자리 색을 기준으로 이어진 비슷한 색(채널별 ±tol)을 고르고 가장자리를 조금 넓힌다.
/// 결과는 maskGrid 크기의 마스크.
Future<Uint8List> magnetSelect(Uint8List jpg, double fx, double fy, int tol) =>
    Isolate.run(() => magnetSelectSync(jpg, fx, fy, tol));

Uint8List magnetSelectSync(Uint8List jpg, double fx, double fy, int tol) {
  final img = cv.imdecode(jpg, cv.IMREAD_COLOR);
  final (gw, gh) = maskGrid(img.cols, img.rows);
  var small = gw == img.cols && gh == img.rows ? img : cv.resize(img, (gw, gh), interpolation: cv.INTER_AREA);
  small = cv.gaussianBlur(small, (5, 5), 0);
  final sx = (fx * gw).floor().clamp(0, gw - 1), sy = (fy * gh).floor().clamp(0, gh - 1);
  final t = tol.clamp(0, 100).toDouble();
  final fm = cv.Mat.zeros(gh + 2, gw + 2, cv.MatType.CV_8UC1);
  cv.floodFill(small, cv.Point(sx, sy), cv.Scalar(0, 0, 0, 0),
      mask: fm,
      loDiff: cv.Scalar(t, t, t, 0),
      upDiff: cv.Scalar(t, t, t, 0),
      flags: 4 | (255 << 8) | _floodFixedRange | _floodMaskOnly);
  var m = fm.region(cv.Rect(1, 1, gw, gh)).clone();
  // 글자 가장자리 번짐까지 덮도록 조금 넓힌다
  m = cv.dilate(m, cv.getStructuringElement(cv.MORPH_ELLIPSE, (3, 3)));
  return Uint8List.fromList(m.data);
}

// ---------------------------------------------------------------- 지우기(채우기)

/// 마스크(격자 크기 gw x gh)의 칠한 곳을 주변 색으로 채운 JPG. 칠한 곳이 없으면 원본 그대로.
Future<Uint8List> eraseMasked(Uint8List jpg, Uint8List mask, int gw, int gh) =>
    Isolate.run(() => eraseMaskedSync(jpg, mask, gw, gh));

Uint8List eraseMaskedSync(Uint8List jpg, Uint8List mask, int gw, int gh) {
  if (maskCount(mask) == 0) return jpg;
  final img = cv.imdecode(jpg, cv.IMREAD_COLOR);
  final out = fillMasked(img, mask, gw, gh);
  return _encode(out);
}

Uint8List _encode(cv.Mat m) =>
    cv.imencode('.jpg', m, params: cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 92])).$2;

/// BGR 이미지의 마스크 영역을 채운 새 이미지. 마스크 바깥은 한 픽셀도 바뀌지 않는다
/// (가장자리 몇 픽셀은 부드럽게 섞는다).
cv.Mat fillMasked(cv.Mat img, Uint8List mask, int gw, int gh) {
  final w = img.cols, h = img.rows;
  var m = cv.Mat.fromList(gh, gw, cv.MatType.CV_8UC1, mask);
  if (gw != w || gh != h) {
    m = cv.resize(m, (w, h), interpolation: cv.INTER_LINEAR);
  }
  final (_, bin) = cv.threshold(m, 100, 255, cv.THRESH_BINARY);
  // 글자 가장자리의 번진 색까지 같이 지운다
  final grow = math.max(2, (math.max(w, h) * 0.002).round());
  final md = cv.dilate(bin, cv.getStructuringElement(cv.MORPH_ELLIPSE, (grow * 2 + 1, grow * 2 + 1)));
  final d = md.data;
  var x0 = w, y0 = h, x1 = -1, y1 = -1;
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      if (d[row + x] != 0) {
        if (x < x0) x0 = x;
        if (x > x1) x1 = x;
        if (y < y0) y0 = y;
        if (y > y1) y1 = y;
      }
    }
  }
  if (x1 < 0) return img;
  // 처리할 범위: 칠한 곳 + 주변 (주변 색을 보려면 여유가 있어야 한다)
  final margin = math.max(24, (math.max(x1 - x0 + 1, y1 - y0 + 1) * 0.5).round());
  final rx0 = math.max(0, x0 - margin), ry0 = math.max(0, y0 - margin);
  final rx1 = math.min(w, x1 + 1 + margin), ry1 = math.min(h, y1 + 1 + margin);
  final rect = cv.Rect(rx0, ry0, rx1 - rx0, ry1 - ry0);
  final roi = img.region(rect).clone();
  final roiMask = md.region(rect).clone();
  final validCount = cv.countNonZero(roiMask);
  if (validCount >= roiMask.rows * roiMask.cols) return img; // 주변 색이 하나도 없다

  final filled = _pushPull(roi, roiMask);

  // 가장자리 부드럽게: 마스크를 흐려 알파로 쓴다 (안쪽은 1, 마스크 밖 멀리는 0)
  final k = math.max(3, (grow | 1));
  final alpha = cv.gaussianBlur(roiMask.convertTo(cv.MatType.CV_32FC1, alpha: 1 / 255), (k, k), 0);
  final aCh = cv.merge(cv.VecMat.fromList([alpha, alpha, alpha]));
  final of = roi.convertTo(cv.MatType.CV_32FC3);
  final res = cv.add(of, cv.multiply(aCh, cv.subtract(filled, of))).convertTo(cv.MatType.CV_8UC3);
  final out = img.clone();
  res.copyTo(out.region(rect));
  return out;
}

/// roi(BGR 8U)의 mask(255 = 채울 곳)를 push-pull 로 메운 CV_32FC3 이미지.
cv.Mat _pushPull(cv.Mat roi, cv.Mat holeMask) {
  const eps = 1e-4;
  // 가중치: 믿을 수 있는 곳(구멍 밖) 1, 구멍 0
  final valid = cv.compare(holeMask, cv.Mat.zeros(holeMask.rows, holeMask.cols, cv.MatType.CV_8UC1), cv.CMP_EQ)
      .convertTo(cv.MatType.CV_32FC1, alpha: 1 / 255);
  final chs = cv.split(roi);
  final vs = <List<cv.Mat>>[
    for (var c = 0; c < 3; c++) [cv.multiply(chs[c].convertTo(cv.MatType.CV_32FC1), valid)]
  ];
  final ws = <cv.Mat>[valid];
  // 내려가기
  while (ws.last.rows > 6 && ws.last.cols > 6 && ws.length < 14) {
    ws.add(cv.pyrDown(ws.last));
    for (var c = 0; c < 3; c++) {
      vs[c].add(cv.pyrDown(vs[c].last));
    }
  }
  final top = ws.length - 1;
  final fills = <cv.Mat>[
    for (var c = 0; c < 3; c++) cv.divide(vs[c][top], cv.addWeighted(ws[top], 1, ws[top], 0, eps))
  ];
  // 올라오기
  for (var l = top - 1; l >= 0; l--) {
    final wl = ws[l];
    final wp = cv.addWeighted(wl, 1, wl, 0, eps);
    // 이 층 가중치가 0.5 이상이면 전부 이 층 값, 그 아래는 비율만큼 섞는다
    final a = cv.min(wl.convertTo(cv.MatType.CV_32FC1, alpha: 2),
        cv.Mat.fromScalar(wl.rows, wl.cols, cv.MatType.CV_32FC1, cv.Scalar(1, 0, 0, 0)));
    for (var c = 0; c < 3; c++) {
      final up = cv.pyrUp(fills[c], dstsize: (wl.cols, wl.rows));
      final own = cv.divide(vs[c][l], wp);
      var f = cv.add(up, cv.multiply(a, cv.subtract(own, up)));
      // 구멍 안쪽을 몇 번 평균 내서 가장자리 색이 매끄럽게 이어지게 한다 (라플라스 방정식 풀이)
      for (var i = 0; i < _relaxIters; i++) {
        f = cv.blur(f, (3, 3));
        f = cv.add(f, cv.multiply(a, cv.subtract(own, f)));
      }
      fills[c] = f;
    }
  }
  return cv.merge(cv.VecMat.fromList(fills));
}

// ---------------------------------------------------------------- 그림자 지우기

/// 문서 사진의 그림자·조명 얼룩 고르게. 종이 바탕 밝기를 추정해(글씨는 큰 팽창으로 지우고 메디안·가우시안 흐림)
/// 원본을 그 바탕으로 나눠 정규화한다. 채널별로 나누므로 색 인쇄는 그대로 남는다.
Future<Uint8List> removeShadows(Uint8List jpg) => Isolate.run(() => removeShadowsSync(jpg));

Uint8List removeShadowsSync(Uint8List jpg) {
  final img = cv.imdecode(jpg, cv.IMREAD_COLOR);
  final w = img.cols, h = img.rows;
  final s = math.min(1.0, 640 / math.max(w, h));
  final sw = math.max(8, (w * s).round()), sh = math.max(8, (h * s).round());
  final small = s < 1 ? cv.resize(img, (sw, sh), interpolation: cv.INTER_AREA) : img;
  // 글씨(어두운 점)를 지우는 팽창: 글자 굵기보다 크게
  final k = math.max(9, (math.max(sw, sh) / 28).round() | 1);
  var bg = cv.dilate(small, cv.getStructuringElement(cv.MORPH_ELLIPSE, (k, k)));
  bg = cv.medianBlur(bg, 2 * (k ~/ 2) + 1 > 255 ? 255 : (2 * (k ~/ 2) + 1));
  final gk = math.max(15, (math.max(sw, sh) / 10).round() | 1);
  bg = cv.gaussianBlur(bg, (gk, gk), 0);
  // 너무 어두운 바탕은 어두운 사진 자체일 수 있으므로 하한을 둔다
  bg = cv.max(bg, cv.Mat.fromScalar(sh, sw, cv.MatType.CV_8UC3, cv.Scalar(40, 40, 40, 0)));
  if (s < 1) bg = cv.resize(bg, (w, h), interpolation: cv.INTER_LINEAR);
  final out = cv.divide(img.convertTo(cv.MatType.CV_32FC3), bg.convertTo(cv.MatType.CV_32FC3), scale: 255)
      .convertTo(cv.MatType.CV_8UC3); // 255 에서 포화
  return _encode(out);
}
