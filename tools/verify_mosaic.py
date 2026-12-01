"""모자이크(scanner.dart 의 mosaicBlock·mosaicNorm)를 같은 방식으로 옮겨 검증한다.
검사: (1) 영역 밖 픽셀 차이 0 (2) 영역 안이 블록 평균값(INTER_AREA 축소)으로 바뀜, 블록 안 표준편차 0
(3) 가린 글자의 고주파 정보가 남지 않음 (4) 여러 영역 (5) 가장자리·작은 영역.
실행: python tools/verify_mosaic.py   (opencv-python, numpy 필요)"""
import cv2
import numpy as np


def mosaic_block(w, h):  # scanner.dart mosaicBlock
    m = min(w, h)
    return min(max(12, int(np.floor(m * 0.2 + 0.5))), m)


def box_px(img, r):  # mosaicNorm 의 정수 픽셀 상자 (cropNorm 과 같은 식)
    rows, cols = img.shape[:2]
    x0 = min(max(int(np.floor(r[0] * cols + 0.5)), 0), cols - 1)
    y0 = min(max(int(np.floor(r[1] * rows + 0.5)), 0), rows - 1)
    x1 = min(max(int(np.floor(r[2] * cols + 0.5)), x0 + 1), cols)
    y1 = min(max(int(np.floor(r[3] * rows + 0.5)), y0 + 1), rows)
    return x0, y0, x1 - x0, y1 - y0


def mosaic(img, boxes):  # scanner.dart mosaicNorm (인코딩 전 배열)
    out = img.copy()
    for r in boxes:
        x0, y0, w, h = box_px(out, r)
        b = mosaic_block(w, h)
        roi = out[y0:y0 + h, x0:x0 + w]
        small = cv2.resize(roi, (-(-w // b), -(-h // b)), interpolation=cv2.INTER_AREA)
        out[y0:y0 + h, x0:x0 + w] = cv2.resize(small, (w, h), interpolation=cv2.INTER_NEAREST)
    return out


def text_page(w=900, h=1200):
    img = np.full((h, w, 3), 245, np.uint8)
    rng = np.random.default_rng(3)
    for i in range(14):  # 글자 같은 고주파 무늬
        cv2.putText(img, f'Name {i} 010-1234-{5600 + i}', (40, 70 + i * 80), cv2.FONT_HERSHEY_SIMPLEX, 1.4, (20, 20, 20), 3)
    img = np.clip(img.astype(int) + rng.integers(-6, 7, img.shape), 0, 255).astype(np.uint8)
    return img


def cells(w, h, b):  # INTER_NEAREST 확대 때 같은 값으로 묶이는 칸 번호 (src = floor(dst * scale))
    nx, ny = -(-w // b), -(-h // b)
    cx = np.floor(np.arange(w) * (nx / w)).astype(int)
    cy = np.floor(np.arange(h) * (ny / h)).astype(int)
    return cy[:, None] * nx + cx[None, :]


def check(name, ok, detail=''):
    print(('통과' if ok else '실패'), name, detail)
    return ok


def run():
    img = text_page()
    allok = True
    boxes = [(0.05, 0.08, 0.60, 0.20)]
    out = mosaic(img, boxes)
    x0, y0, w, h = box_px(img, boxes[0])
    mask = np.zeros(img.shape[:2], bool)
    mask[y0:y0 + h, x0:x0 + w] = True
    diff_out = int(np.abs(out.astype(int) - img.astype(int))[~mask].max())
    allok &= check('영역 밖 차이 0', diff_out == 0, f'최대 차이 {diff_out}')
    b = mosaic_block(w, h)
    lab = cells(w, h, b)
    roi_o, roi_i = out[y0:y0 + h, x0:x0 + w], img[y0:y0 + h, x0:x0 + w]
    worst_std, worst_mean = 0.0, 0.0
    for k in np.unique(lab):
        sel = lab == k
        px = roi_o[sel].astype(float)
        worst_std = max(worst_std, float(px.std(axis=0).max()))
        worst_mean = max(worst_mean, float(np.abs(px.mean(axis=0) - roi_i[sel].astype(float).mean(axis=0)).max()))
    allok &= check('블록 안 표준편차 0', worst_std == 0, f'블록 {b}px, 칸 {len(np.unique(lab))}개, 최대 {worst_std}')
    # INTER_AREA 는 칸 경계가 정수로 안 떨어지면 가중 평균이라 칸 평균과 조금 다를 수 있다
    allok &= check('블록 값 = 원래 칸 평균 (허용 12)', worst_mean <= 12, f'최대 차 {worst_mean:.1f}')
    lap_o = cv2.Laplacian(cv2.cvtColor(out, cv2.COLOR_BGR2GRAY), cv2.CV_64F)[y0 + b:y0 + h - b, x0 + b:x0 + w - b]
    lap_i = cv2.Laplacian(cv2.cvtColor(img, cv2.COLOR_BGR2GRAY), cv2.CV_64F)[y0 + b:y0 + h - b, x0 + b:x0 + w - b]
    # 블록 경계 안쪽 칸에서는 라플라시안이 0 이어야 한다 (경계 픽셀만 값이 있다)
    interior = np.ones_like(lap_o, bool)
    lab_in = lab[b:h - b, b:w - b]
    interior &= (lab_in == np.roll(lab_in, 1, 0)) & (lab_in == np.roll(lab_in, -1, 0)) & \
                (lab_in == np.roll(lab_in, 1, 1)) & (lab_in == np.roll(lab_in, -1, 1))
    allok &= check('고주파 정보 없음', float(np.abs(lap_o[interior]).max()) == 0 and float(np.abs(lap_i).max()) > 100,
                   f'모자이크 {np.abs(lap_o[interior]).max():.0f} / 원본 {np.abs(lap_i).max():.0f}')
    # 원본 글자 복원 시도: 가린 영역과 원래 영역의 상관이 낮아야 한다 (글자가 알아볼 수 없음)
    a = cv2.cvtColor(roi_o, cv2.COLOR_BGR2GRAY).astype(float).ravel()
    c = cv2.cvtColor(roi_i, cv2.COLOR_BGR2GRAY).astype(float).ravel()
    corr = float(np.corrcoef(a, c)[0, 1])
    print('참고: 가린 영역과 원래 영역의 상관', round(corr, 3))

    multi = [(0.05, 0.08, 0.60, 0.20), (0.30, 0.45, 0.95, 0.62), (0.0, 0.95, 1.0, 1.0)]
    out2 = mosaic(img, multi)
    m2 = np.zeros(img.shape[:2], bool)
    for r in multi:
        x, y, ww, hh = box_px(img, r)
        m2[y:y + hh, x:x + ww] = True
    d2 = int(np.abs(out2.astype(int) - img.astype(int))[~m2].max())
    allok &= check('여러 영역: 영역 밖 차이 0', d2 == 0, f'최대 차이 {d2}')
    allok &= check('여러 영역: 안쪽은 바뀜', int(np.abs(out2.astype(int) - img.astype(int))[m2].max()) > 50)

    # 작은 영역(블록이 영역보다 크지 않음), 전체 영역
    tiny = (0.5, 0.5, 0.5 + 5 / 900, 0.5 + 7 / 1200)
    out3 = mosaic(img, [tiny])
    x, y, ww, hh = box_px(img, tiny)
    m3 = np.zeros(img.shape[:2], bool)
    m3[y:y + hh, x:x + ww] = True
    allok &= check('작은 영역: 영역 밖 차이 0', int(np.abs(out3.astype(int) - img.astype(int))[~m3].max()) == 0,
                   f'{ww}x{hh}px 블록 {mosaic_block(ww, hh)}')
    full = mosaic(img, [(0, 0, 1, 1)])
    allok &= check('전체 영역도 오류 없음', full.shape == img.shape)

    # 모자이크 뒤 JPG 로 저장해도 영역 밖 PSNR 40dB 이상 (앱은 품질 92 로 인코딩)
    ok_, enc = cv2.imencode('.jpg', out, [cv2.IMWRITE_JPEG_QUALITY, 92])
    dec = cv2.imdecode(enc, cv2.IMREAD_COLOR)
    base_ok, base_enc = cv2.imencode('.jpg', img, [cv2.IMWRITE_JPEG_QUALITY, 92])
    base = cv2.imdecode(base_enc, cv2.IMREAD_COLOR)
    mse = float(((dec.astype(float) - base.astype(float)) ** 2)[~mask].mean())
    psnr = 99.0 if mse == 0 else 10 * np.log10(255 ** 2 / mse)
    allok &= check('JPG 저장 뒤 영역 밖 PSNR 40dB 이상', psnr >= 40, f'{psnr:.1f}dB')

    # 틀린 구현(영역을 안 가림)은 검사에서 실패해야 한다
    bad = img.copy()
    bad_ok = float(np.abs(bad[y0:y0 + h, x0:x0 + w].astype(float).std())) > 0
    allok &= check('(자기 점검) 가리지 않은 이미지는 블록 표준편차 검사에 걸린다', bad_ok)
    print('전체 결과:', '통과' if allok else '실패')
    return 0 if allok else 1


if __name__ == '__main__':
    raise SystemExit(run())
