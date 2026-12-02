// 모서리 자석의 순수 계산 (OpenCV·Flutter 없이 시험할 수 있게 따로 둔다).
// tools/verify_corner_menu_table.py 의 l_corners, choose_corner 와 같은 규칙.
import 'dart:math' as math;

typedef Pt = (double, double);

/// 모서리 후보: 위치, 두 변 방향(라디안, 첫째는 이전 모서리 쪽 변, 둘째는 다음 모서리 쪽 변), 점수, 찾은 방법
/// (0 = L자, 1 = 종이 색 경계, 2 = 흰 종이 경계).
typedef CornerCand = ({double x, double y, double a1, double a2, double score, int src});

const double cornerAngTol = 8 * math.pi / 180; // 두 변 방향 허용 각
const double cornerCluster = 6; // 같은 자리로 보는 거리 (px, 긴 변 1600 기준)
const int cornerMinSupport = 2; // 같은 자리를 가리켜야 하는 방법 수

double _angDiff(double ang, double ref) {
  final d = (ang - ref + math.pi / 2) % math.pi - math.pi / 2;
  return d.abs();
}

double _dist(Pt a, Pt b) => math.sqrt((a.$1 - b.$1) * (a.$1 - b.$1) + (a.$2 - b.$2) * (a.$2 - b.$2));

/// 직선 두 개의 교점 (점, 방향).
Pt? _intersect(Pt p, Pt r, Pt q, Pt s) {
  final den = r.$1 * s.$2 - r.$2 * s.$1;
  if (den.abs() < 1e-6) return null;
  final t = ((q.$1 - p.$1) * s.$2 - (q.$2 - p.$2) * s.$1) / den;
  return (p.$1 + r.$1 * t, p.$2 + r.$2 * t);
}

/// 선분들(x1, y1, x2, y2)에서 끝이 실제로 만나는 L자 모서리만 고른다.
///
/// 두 선분 모두 교점에서 이웃 모서리 쪽으로만 뻗어야 한다. 교점 바깥으로 [extTol] 넘게 뻗으면
/// 표 안쪽 칸 줄의 + 교차나 T 교차이므로 버린다. 교점에서 [gapTol] 안에서 시작해야 하고,
/// 방향은 지금 윤곽의 두 변과 [cornerAngTol] 안이어야 한다. 교점이 지금 모서리에서 [rMax] 밖이면 버린다.
List<CornerCand> lCorners(List<(double, double, double, double)> segs, List<Pt> quad, int idx,
    double rMax, double extTol, double gapTol) {
  final c = quad[idx];
  final nbs = [quad[(idx + 3) % 4], quad[(idx + 1) % 4]];
  final us = [
    for (final nb in nbs)
      () {
        final l = _dist(nb, c);
        return ((nb.$1 - c.$1) / l, (nb.$2 - c.$2) / l);
      }()
  ];
  final cls = [<(double, double, double, double)>[], <(double, double, double, double)>[]];
  for (final s in segs) {
    final ang = math.atan2(s.$4 - s.$2, s.$3 - s.$1);
    for (var e = 0; e < 2; e++) {
      if (_angDiff(ang, math.atan2(us[e].$2, us[e].$1)) <= cornerAngTol) cls[e].add(s);
    }
  }
  bool endsAt(Pt p, (double, double, double, double) s, Pt u) {
    final ta = (s.$1 - p.$1) * u.$1 + (s.$2 - p.$2) * u.$2;
    final tb = (s.$3 - p.$1) * u.$1 + (s.$4 - p.$2) * u.$2;
    final lo = math.min(ta, tb), hi = math.max(ta, tb);
    return lo >= -extTol && lo <= gapTol && hi >= 2 * gapTol;
  }

  final out = <CornerCand>[];
  for (final s1 in cls[0]) {
    for (final s2 in cls[1]) {
      final p = _intersect((s1.$1, s1.$2), (s1.$3 - s1.$1, s1.$4 - s1.$2), (s2.$1, s2.$2), (s2.$3 - s2.$1, s2.$4 - s2.$2));
      if (p == null || _dist(p, c) > rMax) continue;
      if (!endsAt(p, s1, us[0]) || !endsAt(p, s2, us[1])) continue;
      final l1 = _dist((s1.$1, s1.$2), (s1.$3, s1.$4)), l2 = _dist((s2.$1, s2.$2), (s2.$3, s2.$4));
      out.add((
        x: p.$1,
        y: p.$2,
        a1: math.atan2(s1.$4 - s1.$2, s1.$3 - s1.$1),
        a2: math.atan2(s2.$4 - s2.$2, s2.$3 - s2.$1),
        score: math.min(l1, l2),
        src: 0,
      ));
    }
  }
  return out;
}

/// 후보들 가운데 붙을 모서리를 고른다. 확신이 낮으면 null (움직이지 않는다).
///
/// - 사용자가 놓은 점 [drop]에서 [maxMove] 안의 후보만
/// - 두 변 방향이 지금 윤곽 [quad]의 [idx] 모서리 두 변과 [cornerAngTol] 안인 후보만
/// - 서로 다른 방법 [cornerMinSupport]개 이상이 [cornerCluster] 안의 같은 자리를 가리켜야 한다
/// - 지지 수가 같은 다른 자리가 비슷한 거리에 또 있으면 고르지 않는다
Pt? chooseCorner(List<CornerCand> cands, List<Pt> quad, int idx, Pt drop, double maxMove) {
  final c = quad[idx];
  final p0 = quad[(idx + 3) % 4], p1 = quad[(idx + 1) % 4];
  final ang0 = math.atan2(p0.$2 - c.$2, p0.$1 - c.$1), ang1 = math.atan2(p1.$2 - c.$2, p1.$1 - c.$1);
  final ok = [
    for (final k in cands)
      if (_dist((k.x, k.y), drop) <= maxMove && _angDiff(k.a1, ang0) <= cornerAngTol && _angDiff(k.a2, ang1) <= cornerAngTol)
        k
  ];
  final groups = <(int, double, Pt)>[]; // (지지 방법 수, 놓은 점까지 거리, 위치)
  for (final k in ok) {
    final mem = [for (final o in ok) if (_dist((o.x, o.y), (k.x, k.y)) <= cornerCluster) o];
    final srcs = {for (final o in mem) o.src};
    if (srcs.length < cornerMinSupport) continue;
    var sx = 0.0, sy = 0.0;
    for (final o in mem) {
      sx += o.x;
      sy += o.y;
    }
    final pos = (sx / mem.length, sy / mem.length);
    groups.add((srcs.length, _dist(pos, drop), pos));
  }
  if (groups.isEmpty) return null;
  groups.sort((a, b) => a.$1 != b.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2));
  final best = groups.first;
  for (final o in groups.skip(1)) {
    if (_dist(o.$3, best.$3) > 2 * cornerCluster && o.$1 == best.$1 && o.$2 < 2 * best.$2 + cornerCluster) {
      return null; // 비슷하게 그럴듯한 자리가 둘
    }
  }
  return best.$3;
}
