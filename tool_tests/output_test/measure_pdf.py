"""PDF 안 이미지 배치 상자를 잰다. 외부 라이브러리 없이 표준 라이브러리(re, zlib)만 쓴다.

사용:
  python -I measure_pdf.py idcard   file.pdf     # 카드 상자 85.6x54mm +-0.5mm 검사 (앞뒤 2개 또는 1개)
  python -I measure_pdf.py collage  file.pdf N   # 한 장에 N칸 격자: 겹침 없음, 여백 10mm 이상, 비율 유지
  python -I measure_pdf.py dump     file.pdf     # 이미지 상자만 출력
마지막 줄은 RESULT PASS 또는 RESULT FAIL.

방법: 각 페이지 내용 스트림(FlateDecode 해제)을 훑어 q/Q/cm 으로 변환 행렬을 쌓고,
'/Name Do' 에서 단위 정사각형이 가는 자리(포인트, 위쪽 왼쪽 원점)를 계산한다.
"""
import re
import sys
import zlib

MM = 72 / 25.4


def objects(data):
    """객체 번호 -> 원본 바이트."""
    out = {}
    for m in re.finditer(rb"(\d+) 0 obj(.*?)endobj", data, re.S):
        out[int(m.group(1))] = m.group(2)
    return out


def stream_of(body):
    m = re.search(rb"stream\r?\n(.*?)\r?\nendstream", body, re.S)
    if not m:
        return None
    raw = m.group(1)
    if b"/FlateDecode" in body.split(b"stream")[0]:
        try:
            return zlib.decompress(raw)
        except zlib.error:
            return None
    return raw


def mat_mul(a, b):
    """a 를 먼저 적용한 뒤 b. (a,b,c,d,e,f) 행렬."""
    return (
        a[0] * b[0] + a[1] * b[2], a[0] * b[1] + a[1] * b[3],
        a[2] * b[0] + a[3] * b[2], a[2] * b[1] + a[3] * b[3],
        a[4] * b[0] + a[5] * b[2] + b[4], a[4] * b[1] + a[5] * b[3] + b[5],
    )


def page_list(data):
    objs = objects(data)
    pages = []
    for num, body in sorted(objs.items()):
        head = body.split(b"stream")[0]
        if re.search(rb"/Type\s*/Page(?![s\w])", head):
            mb = re.search(rb"/MediaBox\s*\[([^\]]+)\]", head)
            box = [float(x) for x in mb.group(1).split()] if mb else [0, 0, 595.28, 841.89]
            cont = re.search(rb"/Contents\s*(\d+) 0 R", head)
            cs = re.search(rb"/Contents\s*\[([^\]]*)\]", head)
            if cont:
                refs = [int(cont.group(1))]
            elif cs:
                refs = [int(x) for x in re.findall(rb"(\d+) 0 R", cs.group(1))]
            else:
                refs = []
            content = b"\n".join(stream_of(objs[r]) or b"" for r in refs)
            xo = {}
            xm = re.search(rb"/XObject\s*<<(.*?)>>", head, re.S)
            if xm:
                for name, ref in re.findall(rb"/(\w+)\s+(\d+) 0 R", xm.group(1)):
                    xo[name.decode()] = int(ref)
            pages.append((box, content.decode("latin1"), xo, objs))
    return pages


def boxes_of(page):
    box, content, xo, objs = page
    H = box[3] - box[1]
    ctm = (1, 0, 0, 1, 0, 0)
    stack = []
    res = []
    pat = r"((?:-?[\d.]+\s+){6})cm|\bq\b|\bQ\b|/(\w+)\s+Do"
    for tok in re.finditer(pat, content):
        t = tok.group(0)
        if t == "q":
            stack.append(ctm)
        elif t == "Q":
            ctm = stack.pop() if stack else ctm
        elif tok.group(1) is not None:
            v = tuple(float(x) for x in tok.group(1).split())
            ctm = mat_mul(v, ctm)
        else:
            ref = xo.get(tok.group(2))
            body = objs.get(ref, b"") if ref else b""
            if b"/Image" not in body.split(b"stream")[0]:
                continue
            head = body.split(b"stream")[0]
            pw_ = int(re.search(rb"/Width\s+(\d+)", head).group(1))
            ph_ = int(re.search(rb"/Height\s+(\d+)", head).group(1))
            pts = [(0, 0), (1, 0), (0, 1), (1, 1)]
            xs = [ctm[0] * x + ctm[2] * y + ctm[4] for x, y in pts]
            ys = [ctm[1] * x + ctm[3] * y + ctm[5] for x, y in pts]
            res.append({"x": min(xs), "y": H - max(ys), "w": max(xs) - min(xs), "h": max(ys) - min(ys),
                        "px": (pw_, ph_), "rot": abs(ctm[1]) > 1e-6 or abs(ctm[2]) > 1e-6})
    return H, res


def fmt(b):
    return "x=%.2fmm y=%.2fmm w=%.2fmm h=%.2fmm px=%dx%d%s" % (
        b["x"] / MM, b["y"] / MM, b["w"] / MM, b["h"] / MM, b["px"][0], b["px"][1],
        " (회전)" if b["rot"] else "")


def overlap(A, C):
    return (A["x"] < C["x"] + C["w"] - 1e-6 and C["x"] < A["x"] + A["w"] - 1e-6 and
            A["y"] < C["y"] + C["h"] - 1e-6 and C["y"] < A["y"] + A["h"] - 1e-6)


def main():
    mode, path = sys.argv[1], sys.argv[2]
    data = open(path, "rb").read()
    pages = page_list(data)
    ok = True
    print("pages", len(pages))
    allb = []
    for i, pg in enumerate(pages):
        H, bs = boxes_of(pg)
        print("page", i + 1, "images", len(bs))
        for b in bs:
            print("  ", fmt(b))
        allb.append((H, bs))
    if not pages:
        ok = False
    if mode == "idcard":
        H, bs = allb[0]
        if len(pages) != 1 or len(bs) not in (1, 2):
            print("FAIL: 쪽 수/이미지 수", len(pages), len(bs))
            ok = False
        for b in bs:
            for name, v, ref in (("w", b["w"] / MM, 85.6), ("h", b["h"] / MM, 54.0)):
                err = abs(v - ref)
                print("  카드 %s %.3fmm (기준 %.1f, 오차 %.3f)" % (name, v, ref, err))
                if err > 0.5:
                    ok = False
        if len(bs) == 2 and not (bs[0]["y"] + bs[0]["h"] <= bs[1]["y"] + 1e-6):
            print("FAIL: 위아래로 겹침")
            ok = False
    elif mode == "collage":
        n = int(sys.argv[3])
        for H, bs in allb:
            if len(bs) > n:
                print("FAIL: 칸 수 초과")
                ok = False
            for a in range(len(bs)):
                for c in range(a + 1, len(bs)):
                    if overlap(bs[a], bs[c]):
                        print("FAIL: 겹침", a, c)
                        ok = False
            for b in bs:
                if abs((b["w"] / b["h"]) / (b["px"][0] / b["px"][1]) - 1) > 0.002:
                    print("FAIL: 비율 변함")
                    ok = False
                if (b["x"] < 10 * MM - 0.01 or b["y"] < 10 * MM - 0.01 or
                        b["x"] + b["w"] > 595.2756 - 10 * MM + 0.01 or b["y"] + b["h"] > H - 10 * MM + 0.01):
                    print("FAIL: 여백 10mm 안쪽을 침범")
                    ok = False
    print("RESULT PASS" if ok else "RESULT FAIL")
    sys.exit(0 if ok else 1)


main()
