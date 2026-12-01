"""scanner.dart 의 removeWatermarkPage / removeMoirePage 를 Python OpenCV 로 똑같이 옮겨 합성 시험으로 검증한다.
(Dart 쪽은 PC 에서 실행할 수 없으므로 이 파일이 매개변수의 근거다. 상수를 바꾸면 Dart 도 같이 바꾼다.)
실행: python tools/verify_watermark_moire.py
"""
import cv2
import numpy as np

# ───────────── 워터마크 ─────────────
WM_FAINT = 8          # 종이보다 이만큼 이상 어두워야 후보 (JPEG 잡음 방지)
WM_INK = 100          # 종이보다 이만큼 이상 어두우면 본문 글씨 (보존)
WM_MIN_RATIO = 0.003  # 후보가 이보다 적으면 변화 없음으로 본다


def remove_watermark(img):
    """(결과, 지운 비율 0~1). 비율 0 이면 원본 그대로."""
    h, w = img.shape[:2]
    s = min(1.0, 1000 / max(w, h))
    small = cv2.resize(img, (round(w * s), round(h * s)), interpolation=cv2.INTER_AREA) if s < 1 else img
    sh, sw = small.shape[:2]
    sn = sw * sh
    g = cv2.GaussianBlur(cv2.cvtColor(small, cv2.COLOR_BGR2GRAY), (3, 3), 0)
    hist = np.bincount(g.ravel(), minlength=256)
    acc, paper = 0, 200
    for v in range(256):
        acc += hist[v]
        if acc >= sn * 0.75:
            paper = v
            break
    ink = (g < paper - WM_INK).astype(np.uint8) * 255
    ink = cv2.dilate(ink, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5)))
    cand = ((g < paper - WM_FAINT) & (ink == 0)).astype(np.uint8) * 255
    cand = cv2.morphologyEx(cand, cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (3, 3)))
    covered = int(np.count_nonzero(cand))
    if covered < sn * WM_MIN_RATIO:
        return img, 0.0
    cand = cv2.dilate(cand, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5)))
    cand[ink > 0] = 0
    # 종이 자리: 후보도 글씨도 아닌 곳의 색을 넓게 번지게 (정규화 흐림)
    valid = ((cand == 0) & (ink == 0)).astype(np.float32)
    k = max(31, (min(sw, sh) // 8) | 1)
    eps = 0.02
    paper_c = small[valid > 0].mean(axis=0) if (valid > 0).any() else np.array([paper] * 3)
    den = cv2.blur(valid, (k, k)) + eps
    fill = np.zeros_like(small)
    for c in range(3):
        num = cv2.blur(small[:, :, c].astype(np.float32) * valid, (k, k)) + paper_c[c] * eps
        fill[:, :, c] = np.clip(num / den, 0, 255).astype(np.uint8)
    up = cv2.resize(fill, (w, h), interpolation=cv2.INTER_CUBIC) if s < 1 else fill
    um = cv2.resize(cand, (w, h), interpolation=cv2.INTER_NEAREST) if s < 1 else cand
    # 후보 자리에서 채울 색이 더 밝을 때만 덮어쓴다 (어두워지는 일은 없다)
    sel = (um > 0)[:, :, None] & (up > img)
    out = np.where(sel, up, img)
    return out, covered / sn


# ───────────── 모아레 ─────────────
MO_MAXSIDE = 1600
MO_PEAK_T = 2.4     # 로그 스펙트럼이 주변 평균보다 이만큼(자연로그) 높고 11x11 안의 최대면 피크 (깨끗한 글자 문서는 1.8 이하, 무늬 있으면 2.8 이상)
MO_RMIN = 0.02      # 이보다 낮은 주파수(글줄·글자 구조)는 건드리지 않음 (cycles/pixel)
MO_LMIN = 8.0       # 피크의 로그 크기가 이보다 작으면 잡음(특히 고주파 빈 영역)이라 무시
MO_RMAX = 0.4       # 이보다 높은 주파수(나이키스트 근처, 확대·압축 잔재)는 보지 않음 (각 축, cycles/pixel)
MO_AXIS = 2         # 축 근처(수평·수직 글줄 하모닉) 제외 폭 (칸)
MO_MAXPEAKS = 40    # 피크가 이보다 많으면 무늬가 아니라 글자 구조로 본다
MO_NOTCH = 9        # 깎는 지름 (칸)


def moire_mask(g):
    """g: float32 회색 (패딩된 크기). 반환: (필터 마스크 float32(0~1, 원점이 모서리), 피크 수)."""
    H, W = g.shape
    win = np.outer(np.hanning(H), np.hanning(W)).astype(np.float32)
    F = cv2.dft((g - g.mean()) * win, flags=cv2.DFT_COMPLEX_OUTPUT)
    mag = np.fft.fftshift(cv2.magnitude(F[:, :, 0], F[:, :, 1]))
    lm = np.log(1 + mag)
    bg = cv2.blur(lm, (31, 31))
    lmax = lm == cv2.dilate(lm, cv2.getStructuringElement(cv2.MORPH_RECT, (11, 11)))
    peaks = (((lm - bg) > MO_PEAK_T) & lmax & (lm > MO_LMIN)).astype(np.uint8) * 255
    yy, xx = np.mgrid[0:H, 0:W]
    cy, cx = H // 2, W // 2
    fr = np.hypot((yy - cy) / H, (xx - cx) / W)
    peaks[fr < MO_RMIN] = 0
    peaks[(np.abs(yy - cy) > MO_RMAX * H) | (np.abs(xx - cx) > MO_RMAX * W)] = 0
    peaks[(np.abs(yy - cy) <= MO_AXIS) | (np.abs(xx - cx) <= MO_AXIS)] = 0
    notch = cv2.dilate(peaks, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (MO_NOTCH, MO_NOTCH)))
    n, _ = cv2.connectedComponents(notch, connectivity=8)
    n -= 1
    if n == 0 or n > MO_MAXPEAKS:
        return None, n
    m = 1 - cv2.GaussianBlur(notch, (5, 5), 0).astype(np.float32) / 255
    return np.fft.ifftshift(m), n


def remove_moire(img):
    """(결과, 바뀐 정도(평균 밝기 변화량)). 0 이면 원본 그대로."""
    h, w = img.shape[:2]
    s = min(1.0, MO_MAXSIDE / max(w, h))
    small = cv2.resize(img, (round(w * s), round(h * s)), interpolation=cv2.INTER_AREA) if s < 1 else img
    sh, sw = small.shape[:2]
    gray = cv2.cvtColor(small, cv2.COLOR_BGR2GRAY).astype(np.float32)
    H, W = cv2.getOptimalDFTSize(sh), cv2.getOptimalDFTSize(sw)
    padded = cv2.copyMakeBorder(gray, 0, H - sh, 0, W - sw, cv2.BORDER_REFLECT)
    m, n = moire_mask(padded)
    if m is None:
        return img, 0.0
    m2 = np.dstack([m, m])
    corr = np.zeros((sh, sw, 3), np.float32)
    for c in range(3):
        ch = cv2.copyMakeBorder(small[:, :, c].astype(np.float32), 0, H - sh, 0, W - sw, cv2.BORDER_REFLECT)
        F = cv2.dft(ch, flags=cv2.DFT_COMPLEX_OUTPUT)
        back = cv2.idft(F * m2, flags=cv2.DFT_INVERSE | cv2.DFT_SCALE | cv2.DFT_REAL_OUTPUT)
        corr[:, :, c] = back[:sh, :sw] - small[:, :, c]
    amount = float(np.abs(corr).mean())
    if amount < 0.3:
        return img, 0.0
    if s < 1:
        corr = cv2.resize(corr, (w, h), interpolation=cv2.INTER_CUBIC)
    out = np.clip(img.astype(np.float32) + corr, 0, 255).astype(np.uint8)
    return out, amount


# ───────────── 합성 시험 ─────────────
def gm(im):
    return cv2.cvtColor(im, cv2.COLOR_BGR2GRAY).astype(np.float32)


def doc_page(paper=(250, 250, 250), w=900, h=1200, seed=1):
    rng = np.random.RandomState(seed)  # 줄마다 다른 글자·단어 길이 (똑같이 반복되는 줄은 비현실적인 스펙트럼 피크를 만든다)
    img = np.full((h, w, 3), paper, np.uint8)
    letters = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'
    for i in range(18):
        words = [''.join(rng.choice(list(letters), rng.randint(2, 9))) for _ in range(rng.randint(4, 7))]
        cv2.putText(img, ' '.join(words), (60 + rng.randint(0, 20), 90 + i * 60 + rng.randint(-2, 3)),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.9, (30, 30, 30), 2, cv2.LINE_AA)
    return img


def add_watermark(img, color=(150, 150, 150), alpha=0.35):
    h, w = img.shape[:2]
    big = np.zeros((h, w), np.uint8)
    cv2.putText(big, 'COPY', (120, 700), cv2.FONT_HERSHEY_DUPLEX, 7, 255, 28, cv2.LINE_AA)
    big = cv2.warpAffine(big, cv2.getRotationMatrix2D((w / 2, h / 2), 35, 1), (w, h))
    a = (big.astype(np.float32) / 255 * alpha)[:, :, None]
    out = img.astype(np.float32) * (1 - a) + np.array(color, np.float32) * a  # 본문 위에도 반투명
    return np.clip(out, 0, 255).astype(np.uint8), big > 128


def test_watermark():
    print('== 워터마크 ==')
    ok_all = True
    for name, col, al in [('회색 반투명', (150, 150, 150), 0.30), ('붉은색 반투명', (90, 90, 230), 0.30), ('연한 회색', (170, 170, 170), 0.25)]:
        clean = doc_page()
        marked, wm = add_watermark(clean, col, al)
        out, ratio = remove_watermark(marked)
        ink = gm(clean) < 120
        ink_in = cv2.erode(ink.astype(np.uint8), np.ones((3, 3), np.uint8)) > 0
        wm_only = wm & ~cv2.dilate(ink.astype(np.uint8), np.ones((7, 7), np.uint8)).astype(bool)
        paper_v, before, after = gm(clean)[wm_only].mean(), gm(marked)[wm_only].mean(), gm(out)[wm_only].mean()
        kept = (gm(out)[ink_in] < 120).mean()
        ok = abs(after - paper_v) <= 3 and kept >= 0.95
        ok_all &= ok
        print(f'  {name}: 워터마크 영역 평균 밝기 종이 {paper_v:.1f}, 전 {before:.1f}, 후 {after:.1f} / 본문 안쪽 픽셀 유지 {kept*100:.1f}% / 지운비율 {ratio:.3f} -> {"합격" if ok else "불합격"}')
    clean = doc_page()
    out, ratio = remove_watermark(clean)
    print(f'  깨끗한 문서: 지운비율 {ratio:.4f}, 최대 화소 변화 {np.abs(out.astype(int) - clean).max()} -> {"합격" if ratio == 0 else "확인필요"}')
    ok_all &= ratio == 0
    clean = doc_page(paper=(215, 215, 215))
    marked, wm = add_watermark(clean, (120, 120, 120), 0.3)
    out, ratio = remove_watermark(marked)
    ink = gm(clean) < 110
    wm_only = wm & ~cv2.dilate(ink.astype(np.uint8), np.ones((7, 7), np.uint8)).astype(bool)
    print(f'  회색 종이(215): 영역 밝기 종이 {gm(clean)[wm_only].mean():.1f}, 전 {gm(marked)[wm_only].mean():.1f}, 후 {gm(out)[wm_only].mean():.1f}')
    return ok_all


def moire_pattern(h, w, comps):
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    p = np.zeros((h, w), np.float32)
    for fx, fy, amp in comps:
        p += amp * np.sin(2 * np.pi * (fx * xx + fy * yy))
    return p


def band_energy(gray, comps, h, w, r=3):
    """주어진 무늬 주파수 주변(±r 칸)의 스펙트럼 에너지 합."""
    P = np.abs(np.fft.fft2(gray - gray.mean())) ** 2
    e = 0.0
    for fx, fy, _ in comps:
        for sg in (1, -1):
            ky = int(round(sg * fy * h)) % h
            kx = int(round(sg * fx * w)) % w
            for dy in range(-r, r + 1):
                for dx in range(-r, r + 1):
                    e += P[(ky + dy) % h, (kx + dx) % w]
    return e


def test_moire():
    print('== 모아레 ==')
    ok_all = True
    cases = {
        '사인파 1개(주기 약 10px)': [(0.08, 0.05, 22)],
        '사인파 2개(간섭)': [(0.07, 0.04, 18), (0.11, -0.03, 14)],
        '사선 무늬 2개': [(0.045, 0.09, 20), (0.1, 0.1, 10)],
    }
    for name, comps in cases.items():
        clean = doc_page()
        h, w = clean.shape[:2]
        moire = np.clip(clean.astype(np.float32) + moire_pattern(h, w, comps)[:, :, None], 0, 255).astype(np.uint8)
        out, amt = remove_moire(moire)
        e0, e1 = band_energy(gm(moire), comps, h, w), band_energy(gm(out), comps, h, w)
        bgm = cv2.erode((gm(clean) > 200).astype(np.uint8), np.ones((5, 5), np.uint8)) > 0
        inkm = cv2.erode((gm(clean) < 100).astype(np.uint8), np.ones((2, 2), np.uint8)) > 0

        def contrast(im):
            g = gm(im)
            return g[bgm].mean() - g[inkm].mean()
        c_clean, c_out = contrast(clean), contrast(out)
        keep, red = c_out / c_clean, e1 / e0
        ok = red < 0.1 and keep >= 0.9
        ok_all &= ok
        print(f'  {name}: 무늬 대역 에너지 {e0:.3g} -> {e1:.3g} (남은 {red*100:.2f}%) / 글자 대비 원본 {c_clean:.1f}, 처리후 {c_out:.1f} ({keep*100:.1f}%) -> {"합격" if ok else "불합격"}')
    clean = doc_page()
    out, amt = remove_moire(clean)
    print(f'  깨끗한 문서: 변화량 {amt:.4f}, 최대 화소 변화 {np.abs(out.astype(int) - clean).max()} -> {"합격" if amt == 0 else "확인필요"}')
    ok_all &= amt == 0
    big = cv2.resize(doc_page(), (1800, 2400), interpolation=cv2.INTER_LINEAR)
    comps = [(0.04, 0.025, 20)]
    mo = np.clip(big.astype(np.float32) + moire_pattern(2400, 1800, comps)[:, :, None], 0, 255).astype(np.uint8)
    out, amt = remove_moire(mo)
    e0, e1 = band_energy(gm(mo), comps, 2400, 1800), band_energy(gm(out), comps, 2400, 1800)
    print(f'  큰 이미지(1800x2400): 무늬 대역 에너지 {e0:.3g} -> {e1:.3g} (남은 {e1/e0*100:.2f}%)')
    ok_all &= e1 / e0 < 0.1
    return ok_all


if __name__ == '__main__':
    a = test_watermark()
    b = test_moire()
    print('전체:', '합격' if a and b else '불합격 있음')
