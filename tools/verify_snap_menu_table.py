"""모니터 식단표 사진에서 변 자석 재현 (고치기 전 snap_edge_v3 / 고친 뒤 snap_edge_v4).

사용: python tools/verify_snap_menu_table.py <식단표 그림 경로> [시행 수]
- 웹 캡처를 원근 변환해 폰 사진처럼 만들고(어두운 모니터 테두리, 흐림, 잡음, 모아레 줄무늬)
- 정답 사각형(흰 표 / 회색 판)에서 모서리를 손 오차만큼 흔들고, 변 위 점을 crop_screen과 같은 위치에 둔 뒤
- 네 변에 자석을 돌려, 가운데 점이 올바른 변(정답 직선 4px 안)에 붙는 비율과 변의 최대 휨(px)을 잰다.
"""
import math
import os
import sys

import cv2
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from snap_edge_v3 import snap_edge_v3  # noqa: E402
from snap_edge_v4 import snap_edge_v4  # noqa: E402

TABLE = [(107, 261), (997, 261), (997, 731), (107, 731)]   # 흰 표 (검은 테두리 안쪽 끝)
PANEL = [(92, 196), (1012, 196), (1012, 843), (92, 843)]   # 바깥 회색 판


def make_photo(src, persp, rng):
    h, w = src.shape[:2]
    W, H = 1600, 1000
    s = 0.75
    dst = np.float32([[60, 40], [60 + w * s, 40], [60 + w * s, 40 + h * s], [60, 40 + h * s]])
    if persp:
        dst += np.float32([[25, 30], [-20, 0], [-35, -10], [15, -25]])
    M = cv2.getPerspectiveTransform(np.float32([[0, 0], [w, 0], [w, h], [0, h]]), dst)
    img = cv2.warpPerspective(src, M, (W, H), borderValue=(28, 28, 30))
    # 모니터를 찍은 사진: 약한 흐림, 모아레(가는 사선 줄무늬), 잡음, 가장자리 어둡게
    img = cv2.GaussianBlur(img, (3, 3), 0).astype(np.float32)
    yy, xx = np.mgrid[0:H, 0:W]
    img *= (1 + 0.04 * np.sin((xx * 0.9 + yy * 0.35)))[..., None]
    img *= (1 - 0.18 * (((xx - W / 2) / W) ** 2 + ((yy - H / 2) / H) ** 2))[..., None]
    img += rng.normal(0, 3, img.shape)
    img = np.clip(img, 0, 255).astype(np.uint8)
    return img, M


def tr(M, pts):
    p = cv2.perspectiveTransform(np.float32([pts]), M)[0]
    return [tuple(map(float, q)) for q in p]


def line_dist(p, a, b):
    a, b, p = map(np.asarray, (a, b, p))
    d = b - a
    return abs(d[0] * (p[1] - a[1]) - d[1] * (p[0] - a[0])) / np.linalg.norm(d)


def edge_points(q, e):
    a, b = np.array(q[e]), np.array(q[(e + 1) % 4])
    if e in (0, 2):  # 위·아래: 조절점 1..5 (7점 중 양 끝 제외)
        ts = [k / 6 for k in range(1, 6)]
    else:            # 좌우: 곡선 위 세 지점
        ts = [0.25, 0.5, 0.75]
    if e == 2:  # 아래 변은 crop_screen에서 좌하→우하 순서
        a, b = np.array(q[3]), np.array(q[2])
    if e == 3:
        a, b = np.array(q[0]), np.array(q[3])
    return [tuple(a + (b - a) * t) for t in ts], ts


def bow_of(res, ts, a, b):
    """점들이 모서리 a-b를 잇는 직선에서 벗어난 최대 거리 (곡선 휨)."""
    return max(line_dist(r, a, b) for r in res)


def ends_of(q, e):
    return (q[0], q[3]) if e == 3 else ((q[3], q[2]) if e == 2 else (q[e], q[(e + 1) % 4]))


def run(src, fn, target, other, persp, trials, seed=1, hand=3.0, mid_err=8.0):
    """가운데 점이 정답 변에 붙은 비율, 엉뚱한 선(정답도 다른 윤곽도 아님)으로 끌려간 비율, 휨(px)."""
    rng = np.random.default_rng(seed)
    ok = wrong = tot = 0
    bows = []
    for _ in range(trials):
        img, M = make_photo(src, persp, rng)
        true_q, other_q = tr(M, target), tr(M, other)
        q = [(x + rng.uniform(-hand, hand), y + rng.uniform(-hand, hand)) for x, y in true_q]
        for e in range(4):
            pts, ts = edge_points(q, e)
            a, b = ends_of(q, e)
            d = np.array(b) - np.array(a)
            n = np.array([-d[1], d[0]]) / np.linalg.norm(d)
            err = rng.uniform(-mid_err, mid_err)  # 사용자가 끈 가운데 점의 손 오차 (휨 모양)
            pts = [tuple(np.array(p) + n * err * 4 * tt * (1 - tt)) for p, tt in zip(pts, ts)]
            res = fn(img, q, e, pts)[0]
            i = len(res) // 2
            dt = line_dist(res[i], *ends_of(true_q, e))
            do = line_dist(res[i], *ends_of(other_q, e))
            moved = np.linalg.norm(np.array(res[i]) - np.array(pts[i]))
            tot += 1
            ok += dt <= 4
            wrong += (dt > 4 and do > 4 and moved > 4)
            bows.append(max(line_dist(r, a, b) for r in res))
    return ok / tot, wrong / tot, float(np.mean(bows)), float(np.max(bows))


def main():
    path = sys.argv[1]
    trials = int(sys.argv[2]) if len(sys.argv) > 2 else 12
    src = cv2.imread(path)
    print('| 대상 | 원근 | 판 | 정답 변에 붙음 | 엉뚱한 선으로 | 평균 휨 px | 최대 휨 px |')
    print('|---|---|---|---|---|---|---|')
    for tname, target, other in (('흰 표', TABLE, PANEL), ('회색 판', PANEL, TABLE)):
        for persp in (False, True):
            for fname, fn in (('전 v3', snap_edge_v3), ('후 v4', snap_edge_v4)):
                r, wr, mb, xb = run(src, fn, target, other, persp, trials)
                print(f'| {tname} | {"있음" if persp else "없음"} | {fname} | {r * 100:.0f}% | {wr * 100:.0f}% | {mb:.1f} | {xb:.1f} |')


def synthetic():
    """회귀 확인: 기존 합성 사진(위 변이 60px 휜 종이, 책상·타일·색 종이·밝은 바닥)에서 위 변 평균 오차."""
    here = os.path.dirname(os.path.abspath(__file__))
    src = open(os.path.join(here, 'verify_edge_snap.py'), encoding='utf-8').read().split('for name, kw in')[0]
    env = {}
    exec(src, env)
    print('| 합성 사진 | 전 v3 오차 px | 후 v4 오차 px |')
    print('|---|---|---|')
    for name, kw in {'책상 위 종이': dict(), '타일 바닥': dict(tile=True), '색 종이(노랑)': dict(paper=(150, 220, 235)),
                     '밝은 바닥+흰 종이': dict(desk=(170, 175, 180), paper=(240, 240, 240))}.items():
        img, top, quad = env['make_photo'](**kw)
        q = list(quad)
        pts = [(q[0][0] + (q[1][0] - q[0][0]) * t, q[0][1] + (q[1][1] - q[0][1]) * t) for t in (1/6, 2/6, 3/6, 4/6, 5/6)]
        errs = []
        for fn in (snap_edge_v3, snap_edge_v4):
            res = fn(img, q, 0, pts)[0]
            errs.append(np.mean([abs(r[1] - env['true_y'](top, r[0])) for r in res]))
        print(f'| {name} | {errs[0]:.1f} | {errs[1]:.1f} |')


if __name__ == '__main__':
    synthetic()
    main()
