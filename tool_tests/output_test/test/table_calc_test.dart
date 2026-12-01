import 'package:output_test/table_calc.dart';
import 'package:test/test.dart';

/// 합성 표: 칸 글자 [cells] (빈 글자는 칸 없음)를 OCR 줄 상자로 만든다.
/// 글자 폭 = 글자 수 x [charW], 높이 [h], 열 사이 간격 [gap], 행 간격 [rowGap], 기울기 [tilt](x 1픽셀당 y 이동).
List<TableLine> synth(
  List<List<String>> cells, {
  double charW = 12,
  double h = 24,
  double gap = 40,
  double rowGap = 26,
  double tilt = 0,
  double x0 = 50,
  double y0 = 60,
}) {
  final nCols = cells.first.length;
  final widths = [
    for (var c = 0; c < nCols; c++)
      cells.map((r) => r[c].runes.length * charW).reduce((a, b) => a > b ? a : b),
  ];
  final out = <TableLine>[];
  for (var r = 0; r < cells.length; r++) {
    var x = x0;
    for (var c = 0; c < nCols; c++) {
      final t = cells[r][c];
      if (t.isNotEmpty) {
        final w = t.runes.length * charW;
        final top = y0 + r * (h + rowGap) + tilt * x;
        out.add(TableLine(t, x, top, x + w, top + h));
      }
      x += widths[c] + gap;
    }
  }
  return out;
}

double matchRate(List<List<String>> got, List<List<String>> want) {
  var ok = 0, all = 0;
  for (var r = 0; r < want.length; r++) {
    for (var c = 0; c < want[r].length; c++) {
      all++;
      if (r < got.length && c < got[r].length && got[r][c] == want[r][c]) ok++;
    }
  }
  return all == 0 ? 1 : ok / all;
}

void check(List<List<String>> want, List<TableLine> lines) {
  // 줄 순서가 섞여 들어와도 같아야 한다
  final shuffled = [...lines.reversed];
  for (final input in [lines, shuffled]) {
    final got = buildTable(input);
    expect(got.length, want.length, reason: '행 수');
    expect(got.first.length, want.first.length, reason: '열 수');
    expect(got, want);
    expect(matchRate(got, want), 1.0);
  }
}

void main() {
  group('합성 표 5종', () {
    test('3x3', () {
      final t = [
        ['번호', '품명', '수량'],
        ['1', '볼펜', '10'],
        ['2', '공책', '25'],
      ];
      check(t, synth(t));
    });

    test('5x4 (글자 길이가 제각각)', () {
      final t = [
        ['동', '호수', '세대주', '연락처'],
        ['101', '1202', '김철수', '010-1111-2222'],
        ['101', '1203', '이영희', '010-3333-4444'],
        ['102', '301', '박민수', '010-5555-6666'],
        ['102', '302', '최', '010-7777-8888'],
      ];
      check(t, synth(t));
    });

    test('열 간격이 좁음', () {
      final t = [
        ['항목', '값', '단위'],
        ['길이', '120', 'mm'],
        ['무게', '3.5', 'kg'],
        ['온도', '-20', 'C'],
      ];
      // 글자 높이 24의 약 1/3 (간격 9px)
      check(t, synth(t, gap: 9));
    });

    test('빈 칸이 있음', () {
      final t = [
        ['이름', '1월', '2월', '3월'],
        ['가', '100', '', '300'],
        ['나', '', '250', ''],
        ['다', '90', '80', '70'],
      ];
      check(t, synth(t));
    });

    test('약간 기울어짐 (가로 600px에서 약 10px 올라감)', () {
      final t = [
        ['번호', '내용', '비고'],
        ['1', '점검 완료', '양호'],
        ['2', '교체 필요', '긴급'],
        ['3', '이상 없음', ''],
      ];
      check(t, synth(t, tilt: 0.017, rowGap: 30));
    });
  });

  group('경계 조건', () {
    test('빈 입력은 빈 표', () {
      expect(buildTable([]), isEmpty);
      expect(buildTable([const TableLine('  ', 0, 0, 10, 10)]), isEmpty);
    });

    test('한 줄은 1x1', () {
      expect(buildTable([const TableLine('가나다', 5, 5, 50, 25)]), [
        ['가나다']
      ]);
    });

    test('같은 칸의 여러 줄은 왼쪽부터 공백으로 이음', () {
      final got = buildTable([
        const TableLine('서울', 0, 0, 40, 20),
        const TableLine('강남', 44, 0, 84, 20),
        const TableLine('값', 200, 0, 220, 20),
      ]);
      expect(got, [
        ['서울 강남', '값']
      ]);
    });

    test('행은 위에서 아래, 모든 행의 길이가 같음', () {
      final t = [
        ['a', 'b'],
        ['c', ''],
        ['', 'd'],
      ];
      final got = buildTable(synth(t));
      expect(got, t);
      expect(got.every((r) => r.length == 2), isTrue);
    });
  });
}
