import 'package:output_test/corner_snap_calc.dart';
import 'package:test/test.dart';

// 좌상 모서리(idx 0)를 (100,100)에 둔 똑바른 윤곽. 이전 모서리(좌하)는 아래, 다음(우상)은 오른쪽.
const quad = [(100.0, 100.0), (900.0, 100.0), (900.0, 700.0), (100.0, 700.0)];
const h = 0.0, v = 1.5707963267948966; // 가로·세로 방향

CornerCand cand(double x, double y, int src, {double a1 = v, double a2 = h}) =>
    (x: x, y: y, a1: a1, a2: a2, score: 0, src: src);

void main() {
  const drop = (100.0, 100.0);
  Pt? pick(List<CornerCand> c, {Pt d = drop}) => chooseCorner(c, quad, 0, d, 60);

  test('두 방법이 같은 자리를 가리키면 붙는다', () {
    final p = pick([cand(110, 108, 0), cand(112, 109, 1)]);
    expect(p!.$1, closeTo(111, 0.01));
    expect(p.$2, closeTo(108.5, 0.01));
  });

  test('한 방법만 가리키면 움직이지 않는다', () {
    expect(pick([cand(110, 108, 0), cand(140, 140, 1)]), isNull);
  });

  test('이동 상한 밖은 받지 않는다', () {
    expect(pick([cand(150, 150, 0), cand(151, 150, 1)]), isNull); // 거리 70 > 60
  });

  test('변 방향이 윤곽과 어긋나면 받지 않는다', () {
    expect(pick([cand(110, 108, 0, a2: 0.3), cand(111, 108, 1, a2: 0.3)]), isNull); // 17도
    expect(pick([cand(110, 108, 0, a2: 0.1), cand(111, 108, 1, a2: 0.1)]), isNotNull); // 5.7도
  });

  test('비슷하게 그럴듯한 자리가 둘이면 움직이지 않는다', () {
    expect(pick([cand(110, 100, 0), cand(110, 101, 1), cand(90, 100, 0), cand(90, 101, 2)]), isNull);
  });

  test('지지가 더 많은 자리가 이긴다', () {
    final p = pick([cand(110, 100, 0), cand(110, 101, 1), cand(110, 100, 2), cand(95, 100, 0), cand(95, 101, 2)]);
    expect(p!.$1, closeTo(110, 0.01));
  });

  group('lCorners', () {
    List<CornerCand> lc(List<(double, double, double, double)> segs) => lCorners(segs, quad, 0, 90, 11, 19);

    test('끝이 만나는 L자는 받는다', () {
      final r = lc([(105, 104, 105, 400), (105, 104, 500, 104)]);
      expect(r.length, 1);
      expect(r.first.x, closeTo(105, 0.01));
      expect(r.first.y, closeTo(104, 0.01));
    });

    test('표 안쪽 칸 줄의 + 교차는 버린다', () {
      expect(lc([(130, 60, 130, 400), (60, 130, 500, 130)]), isEmpty);
    });

    test('T 교차(한 선이 교점 바깥으로 뻗음)도 버린다', () {
      expect(lc([(105, 40, 105, 400), (105, 130, 500, 130)]), isEmpty);
    });

    test('기운 선분은 변 방향 후보가 아니다', () {
      expect(lc([(105, 104, 205, 400), (105, 104, 500, 104)]), isEmpty); // 약 19도
    });
  });
}
