# lib/erase_ops.dart 의 채우기(push-pull)·그림자 지우기·자석 선택을 같은 순서로 옮겨 합성 이미지로 확인한다.
# 까닭: opencv_dart 는 PC dart test 에서 못 돈다(Flutter 필요, dartcv4 는 CMake+C++ 컴파일러 필요).
# 한계: Dart 코드 자체를 돌린 것이 아니라 같은 알고리즘의 Python 이식이다. 상수·순서를 바꾸면 양쪽을 같이 고칠 것.
# 실행: python erase_verify.py   (numpy, cv2 필요. -I 없이)
import sys
import numpy as np, cv2


RELAX = 3


def push_pull(roi, hole):
    eps = 1e-4
    valid = (hole == 0).astype(np.float32)
    v = [[roi[:, :, c].astype(np.float32) * valid] for c in range(3)]
    ws = [valid]
    while ws[-1].shape[0] > 6 and ws[-1].shape[1] > 6 and len(ws) < 14:
        ws.append(cv2.pyrDown(ws[-1]))
        for c in range(3):
            v[c].append(cv2.pyrDown(v[c][-1]))
    top = len(ws) - 1
    fills = [v[c][top] / (ws[top] + eps) for c in range(3)]
    for l in range(top - 1, -1, -1):
        wl = ws[l]
        a = np.minimum(wl * 2, 1.0)
        for c in range(3):
            up = cv2.pyrUp(fills[c], dstsize=(wl.shape[1], wl.shape[0]))
            own = v[c][l] / (wl + eps)
            f = up + a * (own - up)
            # 구멍 안쪽을 몇 번 평균 내서 경계 색이 직선으로 이어지게 한다 (라플라스 방정식 풀이)
            for _ in range(RELAX):
                f = cv2.blur(f, (3, 3))
                f = f + a * (own - f)
            fills[c] = f
    return np.dstack(fills)


def fill_masked(img, mask):
    h, w = img.shape[:2]
    _, binm = cv2.threshold(mask, 100, 255, cv2.THRESH_BINARY)
    grow = max(2, round(max(w, h) * 0.002))
    md = cv2.dilate(binm, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (grow * 2 + 1, grow * 2 + 1)))
    ys, xs = np.nonzero(md)
    if len(xs) == 0:
        return img
    x0, x1, y0, y1 = xs.min(), xs.max(), ys.min(), ys.max()
    margin = max(24, round(max(x1 - x0 + 1, y1 - y0 + 1) * 0.5))
    rx0, ry0 = max(0, x0 - margin), max(0, y0 - margin)
    rx1, ry1 = min(w, x1 + 1 + margin), min(h, y1 + 1 + margin)
    roi = img[ry0:ry1, rx0:rx1].copy()
    rm = md[ry0:ry1, rx0:rx1].copy()
    if np.count_nonzero(rm) >= rm.size:
        return img
    filled = push_pull(roi, rm)
    k = max(3, grow | 1)
    alpha = cv2.GaussianBlur(rm.astype(np.float32) / 255, (k, k), 0)[:, :, None]
    of = roi.astype(np.float32)
    res = np.clip(np.rint(of + alpha * (filled - of)), 0, 255).astype(np.uint8)
    out = img.copy()
    out[ry0:ry1, rx0:rx1] = res
    return out


def remove_shadows(img):
    h, w = img.shape[:2]
    s = min(1.0, 640 / max(w, h))
    sw, sh = max(8, round(w * s)), max(8, round(h * s))
    small = cv2.resize(img, (sw, sh), interpolation=cv2.INTER_AREA) if s < 1 else img
    k = max(9, round(max(sw, sh) / 28) | 1)
    bg = cv2.dilate(small, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (k, k)))
    bg = cv2.medianBlur(bg, min(255, 2 * (k // 2) + 1))
    gk = max(15, round(max(sw, sh) / 10) | 1)
    bg = cv2.GaussianBlur(bg, (gk, gk), 0)
    bg = np.maximum(bg, 40)
    if s < 1:
        bg = cv2.resize(bg, (w, h), interpolation=cv2.INTER_LINEAR)
    return np.clip(img.astype(np.float32) / bg.astype(np.float32) * 255, 0, 255).astype(np.uint8)


def magnet(img, fx, fy, tol):
    h, w = img.shape[:2]
    s = min(1.0, 1200 / max(w, h))
    gw, gh = max(1, round(w * s)), max(1, round(h * s))
    small = cv2.resize(img, (gw, gh), interpolation=cv2.INTER_AREA) if s < 1 else img.copy()
    small = cv2.GaussianBlur(small, (5, 5), 0)
    sx, sy = min(gw - 1, int(fx * gw)), min(gh - 1, int(fy * gh))
    fm = np.zeros((gh + 2, gw + 2), np.uint8)
    flags = 4 | (255 << 8) | (1 << 16) | (1 << 17)
    cv2.floodFill(small, fm, (sx, sy), (0, 0, 0), (tol,) * 3, (tol,) * 3, flags)
    m = fm[1:gh + 1, 1:gw + 1].copy()
    return cv2.dilate(m, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (3, 3)))


fails = []


def check(name, ok, detail):
    print(('PASS ' if ok else 'FAIL ') + name + ' : ' + detail)
    if not ok:
        fails.append(name)


rng = np.random.default_rng(1)
H, W = 900, 1200
paper = np.array([215, 225, 235], np.float32)  # BGR, 약간 누런 종이
base = np.tile(paper, (H, W, 1)) + rng.normal(0, 2, (H, W, 3)).astype(np.float32)
img = np.clip(base, 0, 255).astype(np.uint8)
for r in range(4):
    cv2.putText(img, 'Hello World 123', (100, 150 + r * 140), cv2.FONT_HERSHEY_SIMPLEX, 2.5, (20, 20, 20), 6, cv2.LINE_AA)

# 1) 글자 한 줄을 칠해 지우기
mask = np.zeros((H, W), np.uint8)
x0, y0, x1, y1 = 90, 100, 700, 170
mask[y0:y1, x0:x1] = 255
out = fill_masked(img, mask)
inner = out[y0 + 8:y1 - 8, x0 + 8:x1 - 8].reshape(-1, 3).astype(np.float32)
diff = np.abs(inner.mean(0) - paper)
before_dark = int((img[y0:y1, x0:x1].min(axis=2) < 100).sum())
after_dark = int((out[y0:y1, x0:x1].min(axis=2) < 100).sum())
check('글자 지움: 영역 평균이 종이색(채널별 차 <= 4)', diff.max() <= 4, f'mean={inner.mean(0).round(1)} 종이={paper} 차={diff.round(2)}')
check('글자 지움: 어두운 픽셀 제거', before_dark > 500 and after_dark == 0, f'전 {before_dark} 후 {after_dark}')
margin = max(2, round(1200 * 0.002)) + 12  # 번짐 확장 + 알파 가장자리
outside = np.ones((H, W), bool)
outside[max(0, y0 - margin):y1 + margin, max(0, x0 - margin):x1 + margin] = False
check('글자 지움: 경계 밖은 한 픽셀도 안 바뀜', np.array_equal(out[outside], img[outside]), f'바뀐 수={int((out[outside] != img[outside]).any(axis=1).sum())}')
check('글자 지움: 아래 글줄 보존', np.array_equal(out[250:320, 90:700], img[250:320, 90:700]), '두 번째 줄 동일')

# 2) 큰 영역(400x400)을 그라데이션 종이 위에서 지우기: 경계 자국
grad = np.zeros((H, W, 3), np.float32)
gx = np.linspace(230, 170, W)[None, :]
for c in range(3):
    grad[:, :, c] = gx + c * 3
g = np.clip(grad + rng.normal(0, 1.5, grad.shape), 0, 255).astype(np.uint8)
cv2.putText(g, 'BIG', (420, 480), cv2.FONT_HERSHEY_SIMPLEX, 5, (10, 10, 10), 14, cv2.LINE_AA)  # 글자 전체가 칠한 영역 안
m2 = np.zeros((H, W), np.uint8)
m2[250:650, 400:800] = 255
o2 = fill_masked(g, m2)
exp = grad[250:650, 400:800]
err = float(np.abs(o2[260:640, 410:790].astype(np.float32) - exp[10:-10, 10:-10]).mean())
inside_ring = float(o2[252:648, 402:404].astype(np.float32).mean())
outside_ring = float(o2[252:648, 396:398].astype(np.float32).mean())
bigdark = int((o2[250:650, 400:800].min(axis=2) < 100).sum())
check('큰 영역(400x400) 그라데이션 복원 오차 <= 4, 글씨 흔적 없음', err <= 4 and bigdark == 0, f'평균 절대오차={err:.2f}, 어두운 픽셀 {bigdark}')
check('큰 영역 경계 단차 <= 3', abs(inside_ring - outside_ring) <= 3, f'안={inside_ring:.1f} 밖={outside_ring:.1f}')

# 3) 그림자
yy, xx = np.mgrid[0:H, 0:W]
shade = 1 - 0.45 * np.clip((xx - 300) / 700, 0, 1)  # 오른쪽으로 갈수록 어두운 그림자
sh = np.clip(img.astype(np.float32) * shade[:, :, None], 0, 255).astype(np.uint8)


def bg_dev(a):  # 글씨가 아닌 곳 밝기의 표준편차
    gray = cv2.cvtColor(a, cv2.COLOR_BGR2GRAY)
    sel = gray > 60
    return float(gray[sel].std()), float(np.percentile(gray[sel], 5)), float(np.percentile(gray[sel], 95))


b = bg_dev(sh)
r = remove_shadows(sh)
a = bg_dev(r)
check('그림자 지우기: 밝기 편차 절반 이하', a[0] <= b[0] * 0.5, f'표준편차 {b[0]:.1f} -> {a[0]:.1f}, 5~95% {b[1]:.0f}~{b[2]:.0f} -> {a[1]:.0f}~{a[2]:.0f}')
right = r[300:700, 1000:1150].reshape(-1, 3).mean(0)
left = r[300:700, 20:90].reshape(-1, 3).mean(0)
dk = int((r[100:170, 100:700].min(axis=2) < 100).sum())
check('그림자 지우기: 글씨는 남음', dk > 500, f'어두운 픽셀 {dk}')
check('그림자 지우기: 왼쪽·오른쪽 종이 밝기 차 <= 6', np.abs(left - right).max() <= 6, f'왼쪽 {left.round(1)} 오른쪽 {right.round(1)}')
red = img.copy()
cv2.putText(red, 'RED', (700, 700), cv2.FONT_HERSHEY_SIMPLEX, 3, (30, 30, 220), 8, cv2.LINE_AA)
rs = np.clip(red.astype(np.float32) * shade[:, :, None], 0, 255).astype(np.uint8)
rr = remove_shadows(rs)
px = rr[660:700, 700:900].reshape(-1, 3)
redpx = px[(px[:, 2].astype(int) - px[:, 0].astype(int)) > 100]
check('그림자 지우기: 색 글씨는 색이 남음(R-B > 100 인 픽셀 존재)', len(redpx) > 200, f'붉은 픽셀 {len(redpx)}')

# 4) 자석: 글자 획을 누르면 그 획만, 종이를 누르면 종이 전체
gm = magnet(img, 124 / W, 125 / H, 25)
t = img.min(axis=2) < 100
gh_, gw_ = gm.shape
sel = gm > 0
tt = cv2.resize(t.astype(np.uint8), (gw_, gh_), interpolation=cv2.INTER_NEAREST)
near = cv2.dilate(tt, np.ones((7, 7), np.uint8)).astype(bool)
prec = float((sel & near).sum() / sel.sum()) if sel.sum() else 0.0
print('  글자 위 누른 자리 어두움:', int(img[125, 124].min()), '선택 픽셀', int(sel.sum()))
check('자석: 글자를 누르면 글자 부근만 선택', 0 < sel.sum() < 0.1 * gw_ * gh_ and prec > 0.9, f'선택 {int(sel.sum())}px, 글자 부근 비율 {prec:.2f}')
pm = magnet(img, 0.9, 0.9, 25)
check('자석: 종이를 누르면 종이 대부분 선택', (pm > 0).mean() > 0.8, f'선택 비율 {(pm > 0).mean():.2f}')
pm2 = magnet(img, 0.9, 0.9, 0)
check('자석: 허용오차가 듣는다(0 < 25)', (pm2 > 0).mean() < (pm > 0).mean(), f'tol0 {(pm2 > 0).mean():.3f} < tol25 {(pm > 0).mean():.3f}')

# 5) 전부 칠하면 원본 그대로(검은 화면 방지)
full = np.full((H, W), 255, np.uint8)
check('전체 칠하면 원본 반환', np.array_equal(fill_masked(img, full), img), '그대로')

print('\nRESULT', ('FAIL ' + ','.join(fails)) if fails else 'PASS')
sys.exit(1 if fails else 0)
