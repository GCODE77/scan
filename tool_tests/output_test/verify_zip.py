"""암호 ZIP 독립 검증 (archive 코드를 쓰지 않는 별도 구현).

archive 4.5.2 의 암호 ZIP 은 WinZip AES(ZipCrypto 아님)라서 Python 표준 zipfile 은 못 푼다.
그래서 이 파일에 순수 Python AES-CTR(WinZip AES, PBKDF2-HMAC-SHA1) 해독기를 넣었다.
pyzipper 가 설치돼 있으면 그것으로도 한 번 더 읽어 본다.

사용: python -I verify_zip.py <zip> <맞는암호> [틀린암호]
마지막 줄: RESULT PASS 또는 RESULT FAIL
"""
import hashlib
import hmac
import struct
import sys
import zlib

# ---------- 최소 AES (블록 암호화만) ----------
_SBOX = [0] * 256


def _init_sbox():
    p = q = 1
    while True:
        p = p ^ ((p << 1) & 0xFF) ^ (0x1B if p & 0x80 else 0)
        q ^= q << 1
        q ^= q << 2
        q ^= q << 4
        q &= 0xFF
        if q & 0x80:
            q ^= 0x09
        x = q ^ ((q << 1) | (q >> 7)) ^ ((q << 2) | (q >> 6)) ^ ((q << 3) | (q >> 5)) ^ ((q << 4) | (q >> 4))
        _SBOX[p] = (x ^ 0x63) & 0xFF
        if p == 1:
            break
    _SBOX[0] = 0x63


_init_sbox()


def _xt(a):
    return (((a << 1) ^ 0x1B) & 0xFF) if a & 0x80 else (a << 1)


def _expand(key):
    nk = len(key) // 4
    nr = nk + 6
    w = [list(key[4 * i:4 * i + 4]) for i in range(nk)]
    rc = 1
    for i in range(nk, 4 * (nr + 1)):
        t = list(w[i - 1])
        if i % nk == 0:
            t = t[1:] + t[:1]
            t = [_SBOX[b] for b in t]
            t[0] ^= rc
            rc = _xt(rc)
        elif nk > 6 and i % nk == 4:
            t = [_SBOX[b] for b in t]
        w.append([w[i - nk][j] ^ t[j] for j in range(4)])
    return [sum(w[4 * r:4 * r + 4], []) for r in range(nr + 1)], nr


def _enc_block(ks, blk):
    rk, nr = ks
    s = [blk[i] ^ rk[0][i] for i in range(16)]  # 열 우선: s[4*c + r]
    for r in range(1, nr + 1):
        s = [_SBOX[b] for b in s]
        s = [s[4 * ((i // 4 + i % 4) % 4) + i % 4] for i in range(16)]  # ShiftRows
        if r != nr:  # MixColumns
            o = []
            for c in range(4):
                a = s[4 * c:4 * c + 4]
                o += [
                    _xt(a[0]) ^ (_xt(a[1]) ^ a[1]) ^ a[2] ^ a[3],
                    a[0] ^ _xt(a[1]) ^ (_xt(a[2]) ^ a[2]) ^ a[3],
                    a[0] ^ a[1] ^ _xt(a[2]) ^ (_xt(a[3]) ^ a[3]),
                    (_xt(a[0]) ^ a[0]) ^ a[1] ^ a[2] ^ _xt(a[3]),
                ]
            s = o
        s = [s[i] ^ rk[r][i] for i in range(16)]
    return bytes(s)


def _selftest():
    # FIPS-197 부록 C.1 (AES-128), C.3 (AES-256)
    pt = bytes.fromhex('00112233445566778899aabbccddeeff')
    assert _enc_block(_expand(bytes(range(16))), pt).hex() == '69c4e0d86a7b0430d8cdb78070b4c55a', 'AES-128 자체 시험 실패'
    assert _enc_block(_expand(bytes(range(32))), pt).hex() == '8ea2b7ca516745bfeafc49904b496089', 'AES-256 자체 시험 실패'


def aes_ctr(key, data):
    """WinZip AES: 카운터는 1부터 시작, 리틀엔디안 16바이트."""
    ks = _expand(key)
    out = bytearray()
    ctr = 1
    for i in range(0, len(data), 16):
        k = _enc_block(ks, ctr.to_bytes(16, 'little'))
        out += bytes(a ^ b for a, b in zip(data[i:i + 16], k))
        ctr += 1
    return bytes(out)


def read_entries(buf):
    eocd = buf.rfind(b'PK\x05\x06')
    total, _cdsize, cdoff = struct.unpack('<HII', buf[eocd + 10:eocd + 20])
    p = cdoff
    ents = []
    for _ in range(total):
        (_sig, _vm, _vn, fl, cm, _mt, _md, crc, csz, usz, nl, el, cl, _dn, _ia, _ea, lo) = struct.unpack(
            '<IHHHHHHIIIHHHHHII', buf[p:p + 46])
        name = buf[p + 46:p + 46 + nl].decode('utf-8')
        extra = buf[p + 46 + nl:p + 46 + nl + el]
        ents.append(dict(name=name, flags=fl, method=cm, crc=crc, csz=csz, usz=usz, lo=lo, extra=extra))
        p += 46 + nl + el + cl
    return ents


def aes_info(extra):
    i = 0
    while i + 4 <= len(extra):
        hid, sz = struct.unpack('<HH', extra[i:i + 4])
        if hid == 0x9901:
            version = struct.unpack('<H', extra[i + 4:i + 6])[0]
            strength = extra[i + 8]
            real = struct.unpack('<H', extra[i + 9:i + 11])[0]
            return version, strength, real
        i += 4 + sz
    return None


def decrypt(buf, e, pw):
    """맞는 암호면 원본 바이트, 틀리면 None."""
    assert e['method'] == 99, '암호화(AES)된 항목이 아님'
    ver, strength, real = aes_info(e['extra'])
    lo = e['lo']
    nl, el = struct.unpack('<HH', buf[lo + 26:lo + 30])
    data = buf[lo + 30 + nl + el:lo + 30 + nl + el + e['csz']]
    ksz = {1: 16, 2: 24, 3: 32}[strength]
    slen = {1: 8, 2: 12, 3: 16}[strength]
    salt, pv, body, mac = data[:slen], data[slen:slen + 2], data[slen + 2:-10], data[-10:]
    dk = hashlib.pbkdf2_hmac('sha1', pw.encode('utf-8'), salt, 1000, 2 * ksz + 2)
    if dk[2 * ksz:] != pv:
        return None
    if hmac.new(dk[ksz:2 * ksz], body, hashlib.sha1).digest()[:10] != mac:
        return None
    raw = aes_ctr(dk[:ksz], body)
    if real == 8:
        raw = zlib.decompress(raw, -15)
    if ver == 1:  # AE-1 은 CRC 가 들어 있다 (AE-2 는 0)
        assert (zlib.crc32(raw) & 0xFFFFFFFF) == e['crc'], 'CRC 불일치'
    return raw


def main():
    _selftest()
    path, good = sys.argv[1], sys.argv[2]
    bad = sys.argv[3] if len(sys.argv) > 3 else good + 'x'
    buf = open(path, 'rb').read()
    try:
        import pyzipper
        with pyzipper.AESZipFile(path) as z:
            z.setpassword(good.encode())
            print('pyzipper 읽기', [(n, len(z.read(n))) for n in z.namelist()])
    except ImportError:
        print('pyzipper 없음: 순수 Python 해독기만 사용')
    ents = read_entries(buf)
    ok = True
    for e in ents:
        info = aes_info(e['extra'])
        print('항목', e['name'], '방식=AES' if info else '방식=?', 'AE버전/강도/실제압축=', info, '크기', e['usz'])
        r = decrypt(buf, e, good)
        good_ok = r is not None and len(r) == e['usz']
        print('  맞는 암호:', '풀림' if good_ok else '실패')
        r2 = decrypt(buf, e, bad)
        print('  틀린 암호:', '거절됨' if r2 is None else '풀려버림(실패)')
        ok = ok and good_ok and r2 is None
    # 평문이 그대로 들어 있지 않은지
    if '암호 ZIP 시험'.encode('utf-8') in buf:
        print('평문 노출')
        ok = False
    print('RESULT', 'PASS' if ok else 'FAIL')
    sys.exit(0 if ok else 1)


main()
