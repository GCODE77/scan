import 'package:output_test/edge_snap_calc.dart';
import 'package:test/test.dart';

/// 휨 c인 곡선 위에 경계가 있을 때, 점 i(지금 편차 devs[i])에서 본 오프셋
double offAt(double c, double t, double dev) => c * 4 * t * (1 - t) - dev;

void main() {
  const ts5 = [1 / 6, 2 / 6, 3 / 6, 4 / 6, 5 / 6];
  const zero5 = [0.0, 0.0, 0.0, 0.0, 0.0];

  double? pick(List<double> devs, List<List<(double, double)>> cands, double cu, {double radius = 30}) =>
      chooseBow(devs, ts5, cands, cu, radius, 5, 6, 50);

  test('곧은 변: 표 안쪽 줄이 점 몇 개에만 있어도 곧은 선 유지', () {
    // 진짜 변(오프셋 0)은 모든 점에, 안쪽 줄(-20)은 세 점에, 바깥 줄(+25)은 두 점에
    final cands = [
      [(0.0, 15.0), (-20.0, 30.0)],
      [(0.0, 15.0), (25.0, 30.0)],
      [(0.0, 15.0), (-20.0, 30.0)],
      [(0.0, 15.0), (25.0, 30.0)],
      [(0.0, 15.0), (-20.0, 30.0)],
    ];
    expect(pick(zero5, cands, 0), 0);
  });

  test('평행한 줄이 여럿이면 사용자가 놓은 곳에 가장 가까운 줄 (휨으로만 표현)', () {
    // 사용자가 휨 12로 놓았다. 경계는 휨 10 곡선과 휨 -20 곡선 둘 다 일관됨
    final devs = [for (final t in ts5) 12 * 4 * t * (1 - t)];
    final cands = [
      for (var i = 0; i < 5; i++) [(offAt(10, ts5[i], devs[i]), 20.0), (offAt(-20, ts5[i], devs[i]), 25.0)]
    ];
    expect(pick(devs, cands, 12), closeTo(10, 0.01));
  });

  test('손가락 반경 밖의 선은 모든 점이 맞을 때만', () {
    final cands = [
      for (var i = 0; i < 5; i++)
        if (i < 4) [(offAt(45, ts5[i], 0), 20.0)] else <(double, double)>[]
    ];
    expect(pick(zero5, cands, 0), isNull); // 4/5만 맞음 → 손대지 않음
    final all = [for (var i = 0; i < 5; i++) [(offAt(45, ts5[i], 0), 20.0)]];
    expect(pick(zero5, all, 0), closeTo(45, 0.01)); // 크게 휜 종이: 모두 맞으면 따라감
  });

  test('작은 휨은 곧은 선으로, 상한 넘는 휨은 버림', () {
    final small = [for (var i = 0; i < 5; i++) [(offAt(3, ts5[i], 0), 20.0)]];
    expect(pick(zero5, small, 0), 0);
    final huge = [for (var i = 0; i < 5; i++) [(offAt(80, ts5[i], 0), 20.0)]];
    expect(pick(zero5, huge, 0), isNull);
  });

  test('후보가 없거나 길이가 안 맞으면 null', () {
    expect(pick(zero5, [for (var i = 0; i < 5; i++) <(double, double)>[]], 0), isNull);
    expect(chooseBow([0], [0.5, 0.5], [[]], 0, 10, 5, 4, 50), isNull);
  });

  test('세 점(좌우 변)도 같은 규칙', () {
    const ts3 = [0.25, 0.5, 0.75];
    final cands = [
      [(9.0, 12.0), (22.0, 14.0)],
      [(12.0, 12.0), (24.0, 15.0)],
      [(7.0, 17.0), (22.0, 14.0)],
    ];
    // 지금 휨 0: 가장 가까운 일관된 선은 9~12 근처
    final c = chooseBow([0, 0, 0], ts3, cands, 0, 30, 5, 4, 50)!;
    expect(c, inInclusiveRange(7, 13));
  });

  test('다수 일치 60%: 점 5개 중 2개만 한 곡선에 맞으면 거부', () {
    final cands = [
      for (var i = 0; i < 5; i++) if (i < 2) [(offAt(10, ts5[i], 0), 20.0)] else <(double, double)>[]
    ];
    expect(pick(zero5, cands, 0), isNull);
  });

  test('뚜렷함 70%: 약한 곡선이 사용자 휨에 더 가까워도 강한 곡선을 고른다', () {
    final cands = [
      for (var i = 0; i < 5; i++) [(offAt(10, ts5[i], 0), 5.0), (offAt(20, ts5[i], 0), 20.0)]
    ];
    expect(pick(zero5, cands, 0), closeTo(20, 0.01));
  });
}
