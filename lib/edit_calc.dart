import 'dart:math' as math;

/// 편집 화면 도구의 순수 계산 (기기 없이 시험한다: tool_tests/output_test).

/// 수동 회전 각도 범위 (도)
const double kRotateMax = 45;

/// 슬라이더 값을 -45~45도, 0.1도 단위로 정리한다. 숫자가 아니면 0.
double normalizeRotation(double deg) {
  if (deg.isNaN || deg.isInfinite) return 0;
  final c = deg.clamp(-kRotateMax, kRotateMax).toDouble();
  final r = (c * 10).round() / 10;
  return r == 0 ? 0.0 : r; // -0.0 을 0.0 으로
}

/// 90도 돌리기 누적을 0~3으로 (음수도 받는다).
int normalizeQuarter(int turns) => ((turns % 4) + 4) % 4;

/// 모자이크 세기 단계 수 (1=약 ... 5=강). 3이 예전 고정 값(짧은 변의 20%)과 같다.
const int kMosaicLevels = 5;
const int kMosaicDefaultLevel = 3;
const _levelFrac = [0.08, 0.12, 0.20, 0.30, 0.45];

/// 모자이크 블록 한 변(픽셀): 영역의 짧은 변 x 세기 단계 비율, 최소 12, 영역보다 크지 않게.
int mosaicBlockSize(int w, int h, [int level = kMosaicDefaultLevel]) {
  final m = math.min(w, h);
  if (m <= 0) return 1;
  final l = level.clamp(1, kMosaicLevels);
  return math.min(math.max(12, (m * _levelFrac[l - 1]).round()), m);
}

/// 페이지에 얹는 워터마크 그림의 위치: 가로 너비 비율 [widthFrac](페이지 너비 기준)과 가운데 점(0~1)으로
/// 페이지 안에 들어가는 사각형(왼쪽, 위, 너비, 높이 모두 0~1 비율)을 구한다. 그림 가로세로비는 유지한다.
/// 사각형이 페이지보다 크면 페이지 안으로 줄인다.
({double left, double top, double width, double height}) watermarkPlacement({
  required double pageW,
  required double pageH,
  required double pngW,
  required double pngH,
  required double widthFrac,
  required double cx,
  required double cy,
}) {
  var w = widthFrac.clamp(0.05, 1.0).toDouble();
  var h = w * pageW * (pngH / pngW) / pageH;
  if (h > 1) {
    w /= h;
    h = 1;
  }
  final left = (cx - w / 2).clamp(0.0, 1 - w).toDouble();
  final top = (cy - h / 2).clamp(0.0, 1 - h).toDouble();
  return (left: left, top: top, width: w, height: h);
}
