// 변 자석의 순수 계산 (OpenCV·Flutter 없이 시험할 수 있게 따로 둔다).
// tools/snap_edge_v4.py 의 choose_bow 와 같은 규칙.
import 'dart:math' as math;

/// 변 위의 점들에 맞출 휨(가운데가 모서리 직선에서 벗어난 거리, + 는 종이 바깥쪽)을 고른다.
///
/// 모양은 양 끝(모서리)을 지나는 포물선 하나(`c·4t(1−t)`)뿐이다. 모서리와 어긋나는 평행 이동·기울기를
/// 만들지 않으므로, 점 몇 개가 표 안쪽 줄 같은 엉뚱한 선에 붙어도 변이 S자·W자로 꺾이지 않는다.
///
/// - [devs] 점 i가 지금 모서리 직선에서 바깥쪽으로 벗어난 거리, [ts] 직선 위 위치(0..1)
/// - [cands] 점 i의 경계 후보 (지금 점에서 바깥쪽 오프셋, 색차)
/// - [cu] 지금(사용자가 놓은) 휨, [radius] 손가락 반경: 이 안의 경계를 먼저 본다
/// - [tol] 모델과 후보의 허용 거리, [straightTol] 이보다 작은 휨은 곧은 선으로, [maxBow] 휨 상한
///
/// 반경 안에서는 점의 60% 이상이, 반경 밖(크게 휜 종이)에서는 모든 점이 한 곡선에 맞아야 한다.
/// 뚜렷한(가장 센 것의 70% 이상) 곡선 가운데 [cu]에 가장 가까운 것을 고른다. 없으면 null(손대지 않음).
double? chooseBow(List<double> devs, List<double> ts, List<List<(double, double)>> cands, double cu,
    double radius, double tol, double straightTol, double maxBow) {
  final n = devs.length;
  if (n == 0 || ts.length != n || cands.length != n) return null;
  double k(int i) => 4 * ts[i] * (1 - ts[i]);
  final tries = <double>{0, cu};
  for (var i = 0; i < n; i++) {
    if (k(i) < 0.3) continue;
    for (final (o, _) in cands[i]) {
      tries.add((devs[i] + o) / k(i));
    }
  }
  final need = math.max(2, (n * 0.6).ceil());
  final valid = <(double, double)>[]; // (휨, 점수)
  final near = <(double, double)>[];
  for (final c in tries) {
    if (c.abs() > maxBow) continue;
    var hit = 0;
    var score = 0.0;
    for (var i = 0; i < n; i++) {
      final want = c * k(i) - devs[i];
      var best = -1.0;
      for (final (o, s) in cands[i]) {
        if ((o - want).abs() <= tol && s > best) best = s;
      }
      if (best >= 0) {
        hit++;
        score += best;
      }
    }
    final inside = (c - cu).abs() <= radius;
    if (hit >= (inside ? need : n)) {
      valid.add((c, score));
      if (inside) near.add((c, score));
    }
  }
  final pool = near.isNotEmpty ? near : valid;
  if (pool.isEmpty) return null;
  final top = pool.map((v) => v.$2).reduce(math.max);
  (double, double)? pick;
  for (final v in pool) {
    if (v.$2 < 0.7 * top) continue;
    if (pick == null ||
        (v.$1 - cu).abs() < (pick.$1 - cu).abs() ||
        ((v.$1 - cu).abs() == (pick.$1 - cu).abs() && v.$2 > pick.$2)) {
      pick = v;
    }
  }
  var c = pick!.$1;
  // 맞는 점들로 최소제곱으로 다시 맞춘다
  var num = 0.0, den = 0.0;
  for (var i = 0; i < n; i++) {
    final want = c * k(i) - devs[i];
    double? o;
    for (final (oo, _) in cands[i]) {
      if ((oo - want).abs() <= tol && (o == null || (oo - want).abs() < (o - want).abs())) o = oo;
    }
    if (o != null) {
      num += k(i) * (devs[i] + o);
      den += k(i) * k(i);
    }
  }
  if (den > 0) c = num / den;
  if (c.abs() < straightTol) c = 0;
  return c;
}
