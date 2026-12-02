"""모서리 자석 전후 비교 (scanner.dart snapCorners + crop_screen._snap 의 Python 이식).

사용: python tools/verify_corner_menu_table.py <식단표 그림 경로> [시행 수]
- 전: 예전 snapCorners(L자 + 종이 색 + 흰 종이 투표, 갈리면 아무거나) + crop_screen 의 6% 문턱.
- 후: lib/corner_snap_calc.dart 와 같은 규칙(l_corners, choose_corner).
- 사진은 verify_snap_menu_table.make_photo 로 만든다(원근, 흐림, 모아레, 잡음).
- 정답 사각형(흰 표 / 회색 판)의 모서리 하나를 사용자가 정답 근처(손 오차)에 놓았다고 보고,
  최종 위치가 정답 4px 밖이고 다른 윤곽 모서리 4px 밖이며 4px 넘게 움직였으면 '엉뚱한 곳'.
"""
import math
import os
import sys

import cv2
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from verify_snap_menu_table import PANEL, TABLE, make_photo, tr  # noqa: E402

DEG = math.pi / 180


# ---------------- 공통: 영상 준비 (_Grad) ----------------
class Grad:
    def __init__(self, img):
        self.s = 1600 / max(img.shape[:2])
        big = cv2.resize(img, (round(img.shape[1] * self.s), round(img.shape[0] * self.s)), interpolation=cv2.INTER_AREA)
        g = cv2.GaussianBlur(cv2.cvtColor(big, cv2.COLOR_BGR2GRAY), (5, 5), 0)
        self.h, self.w = g.shape
        self.edges = cv2.Canny(g, 40, 120)
        lab = cv2.cvtColor(big, cv2.COLOR_BGR2Lab)
        a = lab[..., 1].astype(np.float32) - 128
        b = lab[..., 2].astype(np.float32) - 128
        wv = np.clip(lab[..., 0] - 3 * np.sqrt(a * a + b * b), 0, 255).round().astype(np.uint8)
        self.white = cv2.GaussianBlur(wv, (5, 5), 0).astype(np.float32)
        self.lab = cv2.GaussianBlur(lab, (5, 5), 0).astype(np.float32)

    def dist_at(self, p, c):
        x, y = int(round(p[0])), int(round(p[1]))
        if x < 0 or y < 0 or x >= self.w or y >= self.h:
            return 255.0
        v = self.lab[y, x]
        dl, da, db = (v[0] - c[0]) * 0.5, v[1] - c[1], v[2] - c[2]
        return math.sqrt(dl * dl + da * da + db * db)

    def white_at(self, p):
        x, y = int(round(p[0])), int(round(p[1]))
        return 0.0 if (x < 0 or y < 0 or x >= self.w or y >= self.h) else float(self.white[y, x])


def intersect(l1, l2):
    p, r = l1
    q, s = l2
    den = r[0] * s[1] - r[1] * s[0]
    if abs(den) < 1e-6:
        return None
    t = ((q[0] - p[0]) * s[1] - (q[1] - p[1]) * s[0]) / den
    return p + r * t


def fit_line(pts):
    p = np.array(pts, float)
    for it in range(3):
        m = p.mean(0)
        d = p - m
        sxx, sxy, syy = (d[:, 0] ** 2).sum(), (d[:, 0] * d[:, 1]).sum(), (d[:, 1] ** 2).sum()
        ang = 0.5 * math.atan2(2 * sxy, sxx - syy)
        dr = np.array([math.cos(ang), math.sin(ang)])
        if it == 2:
            break
        dist = np.abs(d[:, 0] * dr[1] - d[:, 1] * dr[0])
        lim = max(2.0, np.sort(dist)[len(dist) // 2] * 3)
        kept = p[dist < lim]
        if len(kept) < 8:
            break
        p = kept
    return m, dr


def hough_segs(g, q, idx):
    c = q[idx]
    diag = (np.linalg.norm(q[2] - q[0]) + np.linalg.norm(q[3] - q[1])) / 2
    r = diag * 0.15
    nb = [q[(idx + 3) % 4], q[(idx + 1) % 4]]
    area = np.array([c, c + (nb[0] - c) * 0.6, c + (nb[1] - c) * 0.6])
    x0 = max(0, math.floor(area[:, 0].min() - r)); y0 = max(0, math.floor(area[:, 1].min() - r))
    x1 = min(g.w, math.ceil(area[:, 0].max() + r)); y1 = min(g.h, math.ceil(area[:, 1].max() + r))
    if x1 - x0 < 10 or y1 - y0 < 10:
        return [], diag, r, nb
    lm = cv2.HoughLinesP(g.edges[y0:y1, x0:x1].copy(), 1, math.pi / 180, 30, minLineLength=diag * 0.06, maxLineGap=10)
    segs = [] if lm is None else [(np.array([a + x0, b + y0], float), np.array([cc + x0, d + y0], float)) for a, b, cc, d in lm.reshape(-1, 4)]
    return segs, diag, r, nb


def seg_dist(p, a, b):
    ab = b - a
    l2 = ab @ ab
    t = 0.0 if l2 == 0 else float(np.clip((p - a) @ ab / l2, 0, 1))
    return float(np.linalg.norm(p - (a + ab * t)))


def ang_diff(v, ang):
    return abs((math.atan2(v[1], v[0]) - ang + math.pi / 2) % math.pi - math.pi / 2)


# ---------------- 전: 예전 snapCorners ----------------
def old_snap_l(g, q, idx):
    segs, diag, r, nb = hough_segs(g, q, idx)
    c = q[idx]
    center = np.mean(q, 0)
    cands = [[], []]
    for e in range(2):
        d = nb[e] - c
        angE = math.atan2(d[1], d[0])
        for a, b in segs:
            if ang_diff(b - a, angE) > 18 * DEG:
                continue
            mid = (a + b) / 2
            if seg_dist(mid, c, nb[e]) > r and np.linalg.norm(mid - c) > r * 2:
                continue
            cands[e].append((a, b))
    best, bs = None, -1e18
    for a1, b1 in cands[0]:
        for a2, b2 in cands[1]:
            p = intersect((a1, b1 - a1), (a2, b2 - a2))
            if p is None or np.linalg.norm(p - c) > r:
                continue
            g1, g2 = seg_dist(p, a1, b1), seg_dist(p, a2, b2)
            if g1 > diag * 0.04 or g2 > diag * 0.04:
                continue
            l1, l2 = np.linalg.norm(b1 - a1), np.linalg.norm(b2 - a2)
            outward = np.linalg.norm(p - center) - np.linalg.norm(c - center)
            score = min(l1, l2) + 0.5 * (l1 + l2) - 2 * (g1 + g2) - 0.6 * np.linalg.norm(p - c) + 1.5 * outward
            if score > bs:
                bs, best = score, p
    return best


def paper_model(g, q, by_color):
    center = np.mean(q, 0)
    inner = []
    for i in range(21):
        for j in range(21):
            top = q[0] + (q[1] - q[0]) * i / 20
            bot = q[3] + (q[2] - q[3]) * i / 20
            inner.append(center + (top + (bot - top) * j / 20 - center) * 0.6)
    if by_color:
        px = []
        for p in inner:
            x, y = int(round(p[0])), int(round(p[1]))
            if 0 <= x < g.w and 0 <= y < g.h:
                px.append(g.lab[y, x])
        if len(px) < 20:
            return None
        px = sorted(px, key=lambda v: v[0])
        bright = np.array(px[len(px) // 2:])
        pc = [sorted(bright[:, k])[len(bright) // 2] for k in range(3)]
        d = sorted(math.sqrt(((e[0] - pc[0]) * 0.5) ** 2 + (e[1] - pc[1]) ** 2 + (e[2] - pc[2]) ** 2) for e in bright)
        dlim = max(12.0, d[int(len(d) * 0.75)] * 1.3)
        return (lambda p: -g.dist_at(p, pc)), -dlim, 15, 20
    w = sorted(g.white_at(p) for p in inner)
    return g.white_at, 0.8 * w[int(len(w) * 0.75)], 25, 35


def snap_by_lines(g, q, idx, by_color):
    """(l1, l2) 두 변 직선 (지나는 점, 방향) 또는 None."""
    c = q[idx]
    center = np.mean(q, 0)
    diag = (np.linalg.norm(q[2] - q[0]) + np.linalg.norm(q[3] - q[1])) / 2
    model = paper_model(g, q, by_color)
    if model is None:
        return None, None
    paper, inT, gap, minDiff = model

    def edge_near(other):
        d = other - c
        ln = np.linalg.norm(d)
        if ln < 10:
            return None
        t = d / ln
        n = np.array([-t[1], t[0]])
        mid = c + d * 0.3
        if (center - mid) @ n < 0:
            n = -n
        band = max(14, round(diag * 0.10))
        pts = []
        for k in range(40):
            p = c + d * (0.03 + 0.92 * k / 39)
            prof = np.array([paper(p + n * j) for j in range(-band - 8, band + 9)])
            cs = np.concatenate([[0], np.cumsum(prof)])
            for i in range(8, len(prof) - 8):
                inside = (cs[i + 7] - cs[i + 2]) / 5
                outside = (cs[i - 1] - cs[i - 6]) / 5
                if inside > inT and outside < inT - gap and inside - outside > minDiff:
                    pts.append(p + n * (i - band - 8))
                    break
        return None if len(pts) < 10 else fit_line(pts)

    return edge_near(q[(idx + 3) % 4]), edge_near(q[(idx + 1) % 4])


def old_snap_by(g, q, idx, by_color):
    c = q[idx]
    diag = (np.linalg.norm(q[2] - q[0]) + np.linalg.norm(q[3] - q[1])) / 2
    l1, l2 = snap_by_lines(g, q, idx, by_color)
    p = None
    if l1 is not None and l2 is not None:
        p = intersect(l1, l2)
    elif l1 is not None or l2 is not None:
        m, dr = l1 if l1 is not None else l2
        p = m + dr * ((c - m) @ dr)
    if p is None or np.linalg.norm(p - c) > diag * 0.15:
        return None
    return p


def old_corner(g, q, idx, drop, frm):
    pl = old_snap_l(g, q, idx)
    pc = old_snap_by(g, q, idx, True)
    pe = old_snap_by(g, q, idx, False)
    cands = [p for p in (pl, pc, pe) if p is not None]
    p = None
    for i in range(len(cands)):
        for j in range(len(cands)):
            if i != j and np.linalg.norm(cands[i] - cands[j]) < 8:
                p = cands[i]
                break
        if p is not None:
            break
    if p is None:
        p = pc if pc is not None else (pl if pl is not None else pe)
    if p is None:
        return drop
    # crop_screen._snap 문턱
    diag = (np.linalg.norm(q[2] - q[0]) + np.linalg.norm(q[3] - q[1])) / 2
    if np.linalg.norm(p - drop) > diag * 0.06:
        return drop
    if frm is not None and np.linalg.norm(p - frm) < np.linalg.norm(drop - frm) * 0.6:
        return drop
    return p


# ---------------- 후: corner_snap_calc.dart 와 같은 규칙 ----------------
ANG_TOL = 8 * DEG       # 두 변 방향 허용 각
CLUSTER = 6.0           # 같은 자리로 보는 거리 (px, 1600 기준)
MIN_SUPPORT = 2         # 같은 자리를 가리켜야 하는 방법 수


def l_corners(segs, quad, idx, r_max, ext_tol, gap_tol):
    """끝이 실제로 만나는 L자만: 두 선분 모두 교점에서 이웃 모서리 쪽으로만 뻗어야 한다(교점 바깥 ext_tol 이하)."""
    c = np.array(quad[idx], float)
    nbs = [np.array(quad[(idx + 3) % 4], float), np.array(quad[(idx + 1) % 4], float)]
    us = [(nb - c) / np.linalg.norm(nb - c) for nb in nbs]
    cls = [[], []]
    for a, b in segs:
        a, b = np.array(a, float), np.array(b, float)
        for e in range(2):
            if ang_diff(b - a, math.atan2(us[e][1], us[e][0])) <= ANG_TOL:
                cls[e].append((a, b))
    out = []
    for a1, b1 in cls[0]:
        for a2, b2 in cls[1]:
            p = intersect((a1, b1 - a1), (a2, b2 - a2))
            if p is None or np.linalg.norm(p - c) > r_max:
                continue
            ok = True
            for (a, b), u in (((a1, b1), us[0]), ((a2, b2), us[1])):
                ta, tb = (a - p) @ u, (b - p) @ u
                lo, hi = min(ta, tb), max(ta, tb)
                if lo < -ext_tol or lo > gap_tol or hi < 2 * gap_tol:
                    ok = False
            if not ok:
                continue
            l1, l2 = np.linalg.norm(b1 - a1), np.linalg.norm(b2 - a2)
            out.append((p[0], p[1], math.atan2(*(b1 - a1)[::-1]), math.atan2(*(b2 - a2)[::-1]), min(l1, l2), 0))
    return out


def choose_corner(cands, quad, idx, drop, max_move):
    """cands: (x, y, 각1, 각2, 점수, 방법). 반환 (x, y) 또는 None(움직이지 않음)."""
    c = np.array(quad[idx], float)
    us = [np.array(quad[(idx + 3) % 4], float) - c, np.array(quad[(idx + 1) % 4], float) - c]
    angs = [math.atan2(u[1], u[0]) for u in us]
    drop = np.array(drop, float)
    ok = []
    for cd in cands:
        p = np.array(cd[:2])
        if np.linalg.norm(p - drop) > max_move:
            continue
        if ang_diff((math.cos(cd[2]), math.sin(cd[2])), angs[0]) > ANG_TOL:
            continue
        if ang_diff((math.cos(cd[3]), math.sin(cd[3])), angs[1]) > ANG_TOL:
            continue
        ok.append(cd)
    groups = []
    for cd in ok:
        p = np.array(cd[:2])
        mem = [o for o in ok if np.linalg.norm(np.array(o[:2]) - p) <= CLUSTER]
        srcs = {o[5] for o in mem}
        if len(srcs) < MIN_SUPPORT:
            continue  # 한 방법만 가리키는 자리는 확신이 낮다 (L자 하나만 받으면 표 판에서 엉뚱한 곳 3~6%)
        pos = np.mean([o[:2] for o in mem], 0)
        groups.append((len(srcs), np.linalg.norm(pos - drop), pos))
    if not groups:
        return None
    groups.sort(key=lambda t: (-t[0], t[1]))
    best = groups[0]
    for o in groups[1:]:
        if np.linalg.norm(o[2] - best[2]) > 2 * CLUSTER and o[0] == best[0] and o[1] < 2 * best[1] + CLUSTER:
            return None  # 비슷하게 그럴듯한 자리가 둘: 확신 낮음
    return best[2]


def new_corner(g, q, idx, drop, frm):
    segs, diag, r, nb = hough_segs(g, q, idx)
    max_move = diag * 0.06
    cands = l_corners(segs, q, idx, max_move * 1.5, diag * 0.01 + 3, diag * 0.02 + 3)
    for src, by_color in ((1, True), (2, False)):
        l1, l2 = snap_by_lines(g, q, idx, by_color)
        if l1 is not None and l2 is not None:
            p = intersect(l1, l2)
            if p is not None:
                cands.append((p[0], p[1], math.atan2(l1[1][1], l1[1][0]), math.atan2(l2[1][1], l2[1][0]), 0.0, src))
    p = choose_corner(cands, q, idx, drop, max_move)
    return drop if p is None else p


def run(src, fn, target, other, persp, trials, seed=7, hand=3.0, drop_err=14.0):
    rng = np.random.default_rng(seed)
    wrong = tot = moved_n = 0
    errs = []
    for _ in range(trials):
        img, M = make_photo(src, persp, rng)
        g = Grad(img)
        true_q = [np.array(p) * g.s for p in tr(M, target)]
        other_q = [np.array(p) * g.s for p in tr(M, other)]
        for idx in range(4):
            q = [p + rng.uniform(-hand, hand, 2) for p in true_q]
            ang = rng.uniform(0, 2 * math.pi)
            drop = true_q[idx] + np.array([math.cos(ang), math.sin(ang)]) * rng.uniform(0, drop_err)
            frm = drop + rng.uniform(-60, 60, 2)
            q[idx] = drop
            res = np.array(fn(g, q, idx, drop, frm), float)
            dt = np.linalg.norm(res - true_q[idx])
            do = min(np.linalg.norm(res - o) for o in other_q)
            mv = np.linalg.norm(res - drop)
            tot += 1
            moved_n += mv > 1
            wrong += dt > 4 and do > 4 and mv > 4
            errs.append(dt)
    return wrong / tot, float(np.mean(errs)), float(np.mean([e <= 4 for e in errs])), moved_n / tot


def main():
    path = sys.argv[1]
    trials = int(sys.argv[2]) if len(sys.argv) > 2 else 6
    src = cv2.imread(path)
    print('| 대상 | 원근 | 판 | 엉뚱한 곳 | 평균 오차 px | 정답 4px 안 | 움직인 비율 |')
    print('|---|---|---|---|---|---|---|')
    for tname, target, other in (('흰 표', TABLE, PANEL), ('회색 판', PANEL, TABLE)):
        for persp in (False, True):
            for fname, fn in (('전', old_corner), ('후', new_corner)):
                w, me, ok, mv = run(src, fn, target, other, persp, trials)
                print(f'| {tname} | {"있음" if persp else "없음"} | {fname} | {w * 100:.0f}% | {me:.1f} | {ok * 100:.0f}% | {mv * 100:.0f}% |')


if __name__ == '__main__':
    main()
