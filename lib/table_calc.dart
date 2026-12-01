// OCR 줄 상자를 행·열로 묶어 셀 표로 만드는 순수 계산 (Flutter 없이 `dart test`로 시험).
// 근사 방식이다: 병합 셀, 괘선 없는 표, 많이 기울어진 표는 틀어질 수 있다.
import 'dart:math' as math;

/// 글자 한 줄과 그 상자 (페이지 픽셀 좌표). OcrLine.box 의 값을 옮겨 담는다.
class TableLine {
  const TableLine(this.text, this.left, this.top, this.right, this.bottom);

  final String text;
  final double left, top, right, bottom;

  double get width => right - left;
  double get height => bottom - top;
  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;
}

class _Row {
  _Row(TableLine l)
      : top = l.top,
        bottom = l.bottom,
        lines = [l];

  double top, bottom;
  final List<TableLine> lines;

  void add(TableLine l) {
    lines.add(l);
    // 행 범위는 구성원의 평균 (약간 기울어져도 한쪽으로 쏠리지 않게)
    top = lines.fold<double>(0, (s, e) => s + e.top) / lines.length;
    bottom = lines.fold<double>(0, (s, e) => s + e.bottom) / lines.length;
  }
}

double _median(List<double> v) {
  if (v.isEmpty) return 0;
  final s = [...v]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

/// 줄들을 세로 겹침으로 행에 묶는다. 위에서 아래 순서, 행 안은 왼쪽부터.
/// 줄의 세로 구간이 행 구간과 (더 작은 쪽 높이의) [overlap] 이상 겹치면 같은 행.
List<List<TableLine>> groupRows(List<TableLine> lines, {double overlap = 0.5}) {
  final sorted = [...lines]..sort((a, b) => a.centerY.compareTo(b.centerY));
  final rows = <_Row>[];
  for (final l in sorted) {
    _Row? best;
    var bestOv = 0.0;
    for (final r in rows) {
      final ov = math.min(r.bottom, l.bottom) - math.max(r.top, l.top);
      final minH = math.min(r.bottom - r.top, l.height);
      if (minH <= 0) continue;
      final frac = ov / minH;
      if (frac >= overlap && frac > bestOv) {
        best = r;
        bestOv = frac;
      }
    }
    if (best == null) {
      rows.add(_Row(l));
    } else {
      best.add(l);
    }
  }
  rows.sort((a, b) => (a.top + a.bottom).compareTo(b.top + b.bottom));
  return [for (final r in rows) r.lines..sort((a, b) => a.left.compareTo(b.left))];
}

/// 전체 줄의 가로 구간을 투영해 빈 틈([minGap] 이상)으로 열 경계를 정한다.
/// 돌려주는 값은 열 사이 경계 x 좌표들 (열 수 - 1개, 오름차순).
List<double> columnBoundaries(List<TableLine> lines, {double? minGap}) {
  if (lines.isEmpty) return const [];
  final gap = minGap ?? math.max(2.0, 0.3 * _median([for (final l in lines) l.height]));
  final iv = [for (final l in lines) (l.left, l.right)]..sort((a, b) => a.$1.compareTo(b.$1));
  final cuts = <double>[];
  var curEnd = iv.first.$2;
  for (var i = 1; i < iv.length; i++) {
    final (s, e) = iv[i];
    if (s - curEnd >= gap) {
      cuts.add((curEnd + s) / 2);
      curEnd = e;
    } else {
      curEnd = math.max(curEnd, e);
    }
  }
  return cuts;
}

/// 줄들을 셀 표로. 같은 칸에 줄이 여럿이면 왼쪽부터 공백으로 이어 붙인다.
/// 모든 행의 길이는 같다. 글자가 하나도 없는 줄은 무시한다.
List<List<String>> buildTable(List<TableLine> input, {double rowOverlap = 0.5, double? minGap}) {
  final lines = [for (final l in input) if (l.text.trim().isNotEmpty && l.width > 0 && l.height > 0) l];
  if (lines.isEmpty) return [];
  final cuts = columnBoundaries(lines, minGap: minGap);
  final nCols = cuts.length + 1;
  int colOf(TableLine l) {
    var c = 0;
    while (c < cuts.length && l.centerX > cuts[c]) {
      c++;
    }
    return c;
  }

  final rows = groupRows(lines, overlap: rowOverlap);
  final table = <List<String>>[];
  for (final r in rows) {
    final cells = List.generate(nCols, (_) => <String>[]);
    for (final l in r) {
      cells[colOf(l)].add(l.text.trim());
    }
    table.add([for (final c in cells) c.join(' ')]);
  }
  return table;
}
