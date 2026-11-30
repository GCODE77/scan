// 콜라주·ID 카드 배치 좌표의 순수 계산. Flutter·OpenCV에 기대지 않는다
// (tool_tests/output_test 에서 순수 Dart 로 시험한다). 길이 단위는 PDF 포인트(1/72 인치), 원점은 왼쪽 위.
import 'dart:math' as math;

const double kPtPerMm = 72 / 25.4;
const double kA4W = 595.2756; // 210mm
const double kA4H = 841.8898; // 297mm

/// 콜라주: 바깥 여백 10mm, 칸 사이 4mm.
const double kCollageMarginMm = 10;
const double kCollageGapMm = 4;

/// 고를 수 있는 콜라주 장수.
const List<int> kCollageCounts = [2, 4, 6, 9];

/// ID 카드 실제 크기(mm), 두 카드 사이 간격, 위쪽 여백.
const double kCardWmm = 85.6;
const double kCardHmm = 54;
const double kCardGapMm = 20;
const double kCardTopMm = 30;

/// 카드 비율과 이 정도(5%) 안이면 같은 모양으로 보고 상자를 꽉 채운다. 벗어나면 안내를 띄운다.
const double kCardAspectTol = 0.05;

/// 위쪽 왼쪽 기준 사각형 (포인트).
class Placed {
  const Placed(this.x, this.y, this.w, this.h);
  final double x, y, w, h;

  double get right => x + w;
  double get bottom => y + h;

  @override
  String toString() => 'Placed($x, $y, $w, $h)';
}

/// 장수 [n]에 맞는 격자 (열, 행). [aspect]는 페이지 평균 가로/세로.
/// 4·9는 정사각 격자, 2·6은 가로/세로 두 방향 중 페이지가 더 크게 들어가는 쪽.
(int, int) collageGrid(int n, double aspect) {
  switch (n) {
    case 4:
      return (2, 2);
    case 9:
      return (3, 3);
    case 2:
    case 6:
      // 첫 후보(세로 문서를 나란히)를 선호하되, 다른 쪽이 10% 넘게 더 크면 그쪽
      final cand = n == 2 ? [(2, 1), (1, 2)] : [(2, 3), (3, 2)];
      double fit((int, int) g) {
        final (cw, ch) = _cellSize(g.$1, g.$2);
        return math.min(ch, cw / math.max(aspect, 0.01)); // 칸 안에서 페이지 높이
      }

      return fit(cand[1]) > fit(cand[0]) * 1.1 ? cand[1] : cand[0];
    default:
      throw ArgumentError('콜라주는 2·4·6·9장만: $n');
  }
}

(double, double) _cellSize(int cols, int rows) {
  final m = kCollageMarginMm * kPtPerMm, g = kCollageGapMm * kPtPerMm;
  return ((kA4W - 2 * m - (cols - 1) * g) / cols, (kA4H - 2 * m - (rows - 1) * g) / rows);
}

/// A4 한 장에 [n]칸 격자를 만들고 [sizes](픽셀 너비, 높이)의 사진을 비율대로 칸 가운데에 넣는다.
/// 돌려주는 목록 길이는 항상 [n]이고, 사진이 모자란 칸은 null(빈칸).
List<Placed?> collageLayout(List<(int, int)> sizes, int n) {
  if (sizes.length > n) throw ArgumentError('사진이 칸보다 많음: ${sizes.length} > $n');
  var aspect = 0.707;
  if (sizes.isNotEmpty) {
    aspect = sizes.map((s) => s.$1 / math.max(1, s.$2)).reduce((a, b) => a + b) / sizes.length;
  }
  final (cols, rows) = collageGrid(n, aspect);
  final (cw, ch) = _cellSize(cols, rows);
  final m = kCollageMarginMm * kPtPerMm, g = kCollageGapMm * kPtPerMm;
  final out = <Placed?>[];
  for (var i = 0; i < n; i++) {
    if (i >= sizes.length) {
      out.add(null);
      continue;
    }
    final (pw, ph) = sizes[i];
    final s = math.min(cw / math.max(1, pw), ch / math.max(1, ph));
    final w = pw * s, h = ph * s;
    final cx = m + (i % cols) * (cw + g), cy = m + (i ~/ cols) * (ch + g);
    out.add(Placed(cx + (cw - w) / 2, cy + (ch - h) / 2, w, h));
  }
  return out;
}

/// 페이지 [count]장을 칸 [n]개짜리 A4 여러 장으로 나눈 (시작, 끝) 목록. 끝은 포함하지 않는다.
List<(int, int)> collageChunks(int count, int n) =>
    [for (var i = 0; i < count; i += n) (i, math.min(count, i + n))];

/// 콜라주 JPG 한 장의 픽셀 크기. [maxSide]가 null이면 300dpi, 아니면 A4 긴 변이 [maxSide].
(int, int) collageCanvasPx(int? maxSide) {
  final long = maxSide ?? 3508;
  final s = long / kA4H;
  return ((kA4W * s).round(), long);
}

/// ID 카드 상자 두 개(앞면, 뒷면): 85.6x54mm, A4 가운데 맞춤 가로, 위쪽 30mm부터 20mm 간격.
List<Placed> idCardBoxes() {
  final w = kCardWmm * kPtPerMm, h = kCardHmm * kPtPerMm;
  final x = (kA4W - w) / 2;
  final top = kCardTopMm * kPtPerMm;
  return [Placed(x, top, w, h), Placed(x, top + h + kCardGapMm * kPtPerMm, w, h)];
}

/// 카드 사진을 상자에 넣는 방법.
class CardFit {
  const CardFit(this.rect, this.rotated, this.fill, this.needsCrop);

  /// 상자 안에서 그림이 놓이는 사각형(회전 뒤 모양 기준).
  final Placed rect;

  /// 세로로 찍힌 사진이라 90도 돌려 넣는지.
  final bool rotated;

  /// 비율이 카드와 같아서 상자를 꽉 채우는지.
  final bool fill;

  /// 카드와 비율이 달라서 '영역 자르기로 카드만 남기세요' 안내가 필요한지.
  final bool needsCrop;
}

/// 사진([pw]x[ph]px)을 카드 상자 [box]에 넣는다. 세로 사진은 돌려서, 비율이 5% 안이면 꽉 채우고
/// 아니면 비율을 지켜 상자 안 가운데에 넣고(찌그러뜨리지 않음) 자르기 안내를 켠다.
CardFit idCardFit(int pw, int ph, Placed box) {
  final rotated = ph > pw;
  final iw = (rotated ? ph : pw).toDouble(), ih = (rotated ? pw : ph).toDouble();
  final ratio = (iw / math.max(1, ih)) / (kCardWmm / kCardHmm); // 1이면 카드와 같은 비율
  if ((ratio - 1).abs() <= kCardAspectTol) {
    return CardFit(box, rotated, true, false);
  }
  final s = math.min(box.w / iw, box.h / ih);
  final w = iw * s, h = ih * s;
  return CardFit(Placed(box.x + (box.w - w) / 2, box.y + (box.h - h) / 2, w, h), rotated, false, true);
}
