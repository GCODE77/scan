"""주석(손글씨·글자) 좌표 변환 검증 (lib/annotation_geom.dart 의 식을 Python 으로 옮겨 실제 OpenCV 이미지에서 확인).

실행: python tools/verify_annotation_geom.py   (opencv-python, numpy 필요. `python -I` 는 numpy 를 못 찾으니 -I 없이)

1. 회전 4방향: flat_to_view 가 cv2.rotate 한 실제 이미지의 점 위치와 같은지 (0.5px 이내)
2. 영역 자르기·복사본: crop_box_px + 좌표 식이 실제 슬라이스(자른 이미지)의 점 위치와 같은지 (0.5px 이내)
3. 기울기 보정: scanner.dart 의 deskewPage 와 같은 규칙으로 돌린 이미지(getRotationMatrix2D(중심 w/2,h/2), warpAffine 같은 크기,
   INTER_CUBIC, BORDER_REPLICATE)에서 점을 실제로 찾아 rotate_point 결과와 2px 이내인지
   (deskewPage 는 출력 크기를 바꾸지 않고, 글줄 각도 best 를 그대로 getRotationMatrix2D 에 준다)
"""
import math
import sys

import cv2
import numpy as np


# ── lib/annotation_geom.dart 를 그대로 옮긴 식 ──
def flat_to_view(p, turns):
    u, v = p
    return {1: (1 - v, u), 2: (1 - u, 1 - v), 3: (v, 1 - u)}.get(turns % 4, (u, v))


def crop_box_px(w, h, box):
    clamp = lambda x, lo, hi: max(lo, min(hi, x))
    rnd = lambda x: int(math.floor(x + 0.5))  # Dart round (양수)
    x0 = clamp(rnd(box[0] * w), 0, w - 1)
    y0 = clamp(rnd(box[1] * h), 0, h - 1)
    x1 = clamp(rnd(box[2] * w), x0 + 1, w)
    y1 = clamp(rnd(box[3] * h), y0 + 1, h)
    return x0, y0, x1, y1


def crop_point(p, w, h, crop):
    x0, y0, x1, y1 = crop
    return ((p[0] * w - x0) / (x1 - x0), (p[1] * h - y0) / (y1 - y0))


def rotate_point(p, angle, w, h):
    r = math.radians(angle)
    c, s = math.cos(r), math.sin(r)
    cx, cy = w / 2, h / 2
    x, y = p[0] * w - cx, p[1] * h - cy
    return ((c * x + s * y + cx) / w, (-s * x + c * y + cy) / h)


def marker_image(w, h, ix, iy, radius=6):
    """흰 바탕에 검은 원 하나 (중심 픽셀 ix, iy). 가장자리 복제에 영향이 없도록 가운데쯤에 둔다."""
    img = np.full((h, w), 255, np.uint8)
    cv2.circle(img, (ix, iy), radius, 0, -1, cv2.LINE_8)
    return img


def find_center(img):
    """검은 덩어리의 무게중심 (픽셀 인덱스 좌표)."""
    ink = (img < 128).astype(np.uint8)
    m = cv2.moments(ink, binaryImage=True)
    if m['m00'] == 0:
        return None
    return m['m10'] / m['m00'], m['m01'] / m['m00']


ROT = {0: None, 1: cv2.ROTATE_90_CLOCKWISE, 2: cv2.ROTATE_180, 3: cv2.ROTATE_90_COUNTERCLOCKWISE}
fail = False

# 1. 회전
worst = 0.0
for w, h in [(300, 400), (640, 480), (37, 23)]:
    for turns in range(4):
        for ix, iy in [(int(w * 0.2), int(h * 0.3)), (int(w * 0.8), int(h * 0.7)), (w // 2, h // 2)]:
            img = marker_image(w, h, ix, iy, 3)
            view = img if ROT[turns] is None else cv2.rotate(img, ROT[turns])
            vh, vw = view.shape
            fx, fy = find_center(view)
            u, v = flat_to_view(((ix + 0.5) / w, (iy + 0.5) / h), turns)
            err = max(abs(u * vw - 0.5 - fx), abs(v * vh - 0.5 - fy))
            worst = max(worst, err)
print(f'1. 회전 4방향 최대 오차 {worst:.3f} px (기준 0.5)')
fail |= worst > 0.5

# 2. 영역 자르기·복사본
rng = np.random.default_rng(5)
worst = 0.0
w, h = 1200, 1600
for _ in range(60):
    l, t = rng.uniform(0, 0.5, 2)
    box = [l, t, l + rng.uniform(0.1, 0.5), t + rng.uniform(0.1, 0.5)]
    x0, y0, x1, y1 = crop_box_px(w, h, box)
    ix, iy = int(rng.integers(x0 + 8, x1 - 8)), int(rng.integers(y0 + 8, y1 - 8))
    img = marker_image(w, h, ix, iy, 5)
    cut = img[y0:y1, x0:x1]  # cropNorm 은 이 슬라이스와 같다
    fx, fy = find_center(cut)
    u, v = crop_point(((ix + 0.5) / w, (iy + 0.5) / h), w, h, (x0, y0, x1, y1))
    cw, ch = x1 - x0, y1 - y0
    worst = max(worst, abs(u * cw - 0.5 - fx), abs(v * ch - 0.5 - fy))
print(f'2. 영역 자르기·복사본 최대 오차 {worst:.3f} px (기준 0.5)')
fail |= worst > 0.5

# 3. 기울기 보정 (deskewPage 규칙)
worst = 0.0
n = 0
for w, h in [(900, 1200), (1200, 900), (1000, 1000), (1500, 2000)]:
    for angle in [-6.0, -3.3, -0.4, 0.3, 1.7, 2.5, 5.9, 6.0]:
        for fx0, fy0 in [(0.25, 0.3), (0.5, 0.5), (0.7, 0.8), (0.15, 0.85)]:
            ix, iy = int(w * fx0), int(h * fy0)
            img = marker_image(w, h, ix, iy, 6)
            m = cv2.getRotationMatrix2D((w / 2, h / 2), angle, 1)  # deskewPage: Point2f(w/2, h/2), 배율 1
            out = cv2.warpAffine(img, m, (w, h), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)  # 크기 그대로
            assert out.shape == (h, w)
            found = find_center(out)
            u, v = rotate_point(((ix + 0.5) / w, (iy + 0.5) / h), angle, w, h)
            err = max(abs(u * w - 0.5 - found[0]), abs(v * h - 0.5 - found[1]))
            worst = max(worst, err)
            n += 1
print(f'3. 기울기 보정 점 {n}개 최대 오차 {worst:.3f} px (기준 2)')
fail |= worst > 2.0

# 방향 확인: 양수 각도에서 오른쪽 점은 위로 (OpenCV 는 반시계)
w = h = 1000
img = marker_image(w, h, 900, 500, 6)
out = cv2.warpAffine(img, cv2.getRotationMatrix2D((w / 2, h / 2), 5, 1), (w, h), borderMode=cv2.BORDER_REPLICATE)
fx, fy = find_center(out)
print(f'   방향: 각도 +5 에서 오른쪽 점의 y {fy:.1f} (500 보다 작아야 위로 간 것)')
fail |= not (fy < 500)

print('실패' if fail else '모두 통과')
sys.exit(1 if fail else 0)
