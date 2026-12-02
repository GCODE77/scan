"""변 자석 v4 (scanner.dart snapEdgePoints의 Python 이식).

v3와 같은 경계 후보(Lab 색차, 경계 뒤가 계속 다른 색)를 쓰되,
- 점마다 '가장 바깥쪽' 하나를 고르지 않고 뚜렷한 후보를 모두 남긴다.
- 변은 양 끝(모서리)을 지나는 휨 하나(c*4t(1-t))로만 맞춘다. 모서리와 어긋나는 평행 이동·기울기는 만들지 않는다.
- 휨 c는 사용자가 놓은 휨 cu에서 손가락 반경 R 안에서만 고른다. 점수가 같으면 cu에 가까운 것.
- |c|가 작으면(직선 허용 편차 안) 직선(c=0)으로 둔다.
- 일관된 후보가 점의 60% 미만이면 손대지 않는다.
"""
import math

import cv2
import numpy as np

from snap_edge_v3 import de


def edge_cands(img, quad, edge, pts):
    """점마다 [(오프셋, 색차)] 목록과 법선, band, diag를 돌려준다 (v3와 같은 기준)."""
    h, w = img.shape[:2]
    lab = cv2.GaussianBlur(cv2.cvtColor(img, cv2.COLOR_BGR2Lab), (5, 5), 0).astype(np.float32)
    q = [np.array(p, float) for p in quad]
    center = np.mean(q, 0)
    diag = (np.linalg.norm(q[2] - q[0]) + np.linalg.norm(q[3] - q[1])) / 2
    a, b = q[edge], q[(edge + 1) % 4]
    d = b - a
    t = d / np.linalg.norm(d)
    n = np.array([-t[1], t[0]])
    if np.dot(center - (a + b) / 2, n) > 0:
        n = -n
    band = max(10, round(diag * 0.07))
    samp = []
    for i in range(21):
        for j in range(21):
            tp = q[0] + (q[1] - q[0]) * i / 20
            bt = q[3] + (q[2] - q[3]) * i / 20
            p = center + (tp + (bt - tp) * j / 20 - center) * 0.6
            x, y = int(round(p[0])), int(round(p[1]))
            if 0 <= x < w and 0 <= y < h:
                samp.append(lab[y, x])
    samp = np.array(samp)
    samp = samp[np.argsort(samp[:, 0])][len(samp) // 2:]
    paper = np.median(samp, 0)

    def at(p):
        x, y = int(round(p[0])), int(round(p[1]))
        return lab[y, x] if 0 <= x < w and 0 <= y < h else np.array([0, 128, 128], np.float32)

    out = []
    for p0 in pts:
        p0 = np.array(p0, float)
        prof = np.array([np.mean([at(p0 + n * j + t * s) for s in (-10, 0, 10)], 0) for j in range(-band - 10, band + 11)])
        m = len(prof)
        cands = []
        for i in range(10, m - 10):
            inside = prof[i - 9:i - 1].mean(0)
            outside = prof[i + 2:i + 10].mean(0)
            s = de(inside, outside)
            if s < 7 or de(inside, paper) > 22:
                continue
            tail = prof[i + 3:min(m, i + 28)]
            if np.mean([de(x, inside) >= 0.5 * s for x in tail]) < 0.8:
                continue
            cands.append((i - band - 10, s))
        loc = [(o, s) for (o, s) in cands if all(s >= s2 for (o2, s2) in cands if abs(o2 - o) <= 6)]
        if loc:
            smax = max(s for _, s in loc)
            loc = [(o, s) for o, s in loc if s >= 0.45 * smax]
        out.append(loc)
    return out, n, band, diag


def choose_bow(devs, ts, cands, cu, radius, tol, straight_tol, max_bow):
    """순수 계산 (Dart edge_snap_calc.chooseBow와 같은 규칙).
    devs[i]: 지금 점 i가 모서리 직선에서 법선(+바깥) 쪽으로 벗어난 거리, ts[i]: 직선 위 위치(0..1),
    cands[i]: 점 i의 경계 후보 [(오프셋, 색차)], cu: 지금 휨(가운데 편차), radius: 손가락 반경,
    tol: 모델과의 허용 거리, straight_tol: 이보다 작은 휨은 직선, max_bow: 휨 상한.
    → 고른 휨 c, 또는 None(손대지 않음)."""
    nP = len(devs)
    tries = {0.0, cu}
    for i in range(nP):
        k = 4 * ts[i] * (1 - ts[i])
        if k < 0.3:
            continue
        for o, _ in cands[i]:
            tries.add((devs[i] + o) / k)
    valid = []  # (휨, 맞은 점 수, 점수)
    for c in sorted(tries):
        if abs(c) > max_bow:
            continue
        score, hit = 0.0, 0
        for i in range(nP):
            want = c * 4 * ts[i] * (1 - ts[i]) - devs[i]
            ss = [s for o, s in cands[i] if abs(o - want) <= tol]
            if ss:
                hit += 1
                score += max(ss)
        # 손가락 반경 안: 점의 60% 이상이 맞으면 된다. 반경 밖(크게 휜 종이): 모든 점이 맞아야 한다
        if hit >= (max(2, math.ceil(nP * 0.6)) if abs(c - cu) <= radius else nP):
            valid.append((c, hit, score))
    near = [v for v in valid if abs(v[0] - cu) <= radius]
    valid = near or valid
    if not valid:
        return None
    # 뚜렷한(가장 센 것의 70% 이상) 일관된 경계 가운데 사용자가 놓은 곳에 가장 가까운 것
    top = max(v[2] for v in valid)
    c = min((v for v in valid if v[2] >= 0.7 * top), key=lambda v: (abs(v[0] - cu), -v[2]))[0]
    # 맞는 점들로 다시 맞춘다 (최소제곱)
    num = den = 0.0
    for i in range(nP):
        k = 4 * ts[i] * (1 - ts[i])
        want = c * k - devs[i]
        os_ = [o for o, s in cands[i] if abs(o - want) <= tol]
        if os_:
            o = min(os_, key=lambda v: abs(v - want))
            num += k * (devs[i] + o)
            den += k * k
    if den > 0:
        c = num / den
    if abs(c) < straight_tol:
        c = 0.0
    return c


def snap_edge_v4(img, quad, edge, pts, ends=None):
    q = [np.array(p, float) for p in quad]
    cands, n, band, diag = edge_cands(img, quad, edge, pts)
    if ends is None:
        ends = (q[edge], q[(edge + 1) % 4])
    a, b = np.array(ends[0], float), np.array(ends[1], float)
    ln = np.linalg.norm(b - a)
    if ln < 10:
        return list(pts), cands
    ts, devs = [], []
    for p in pts:
        p = np.array(p, float)
        ts.append(float(np.clip(np.dot(p - a, b - a) / ln ** 2, 0, 1)))
        devs.append(float(np.dot(p - (a + (b - a) * ts[-1]), n)))
    k_mid = [4 * t * (1 - t) for t in ts]
    cu = max(zip(k_mid, devs))[1] / max(max(k_mid), 1e-6)  # 지금 휨: 가운데에 가장 가까운 점 기준
    radius = max(10.0, diag * 0.04)
    tol = max(5.0, band * 0.08)
    straight = max(4.0, ln * 0.012)
    c = choose_bow(devs, ts, cands, cu, radius, tol, straight, 0.08 * ln)
    if c is None:
        return list(pts), cands
    return [tuple(np.array(p, float) + n * (c * 4 * t * (1 - t) - dv)) for p, t, dv in zip(pts, ts, devs)], cands
