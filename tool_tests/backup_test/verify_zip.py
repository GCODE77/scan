"""백업 ZIP 을 Python zipfile 로 열어 원본 docs 폴더와 대조한다.

사용: python -I verify_zip.py <백업.zip> <docs 폴더>
확인: 항목 이름 집합, 항목 크기, CRC, testzip, 마커 JSON(format 1), 위험한 이름 없음.
끝나면 OK 를 출력하고 종료 코드 0, 어긋나면 사유를 출력하고 1.
"""
import json
import os
import sys
import zipfile
import zlib


def main(zip_path, docs_root):
    errors = []
    expected = {}
    for doc_id in sorted(os.listdir(docs_root)):
        d = os.path.join(docs_root, doc_id)
        if not os.path.isdir(d) or not os.path.exists(os.path.join(d, "doc.json")):
            continue
        for name in sorted(os.listdir(d)):
            p = os.path.join(d, name)
            if os.path.isfile(p) and not name.endswith(".tmp"):
                with open(p, "rb") as f:
                    data = f.read()
                expected["docs/%s/%s" % (doc_id, name)] = (len(data), zlib.crc32(data) & 0xFFFFFFFF)

    with zipfile.ZipFile(zip_path) as z:
        bad = z.testzip()
        if bad is not None:
            errors.append("testzip 실패: %s" % bad)
        infos = {i.filename: i for i in z.infolist()}
        names = [i.filename for i in z.infolist()]
        if len(names) != len(set(names)):
            errors.append("중복 항목 이름")
        if "bookscan_backup.json" not in infos:
            errors.append("마커 파일 없음")
        else:
            m = json.loads(z.read("bookscan_backup.json").decode("utf-8"))
            if m.get("format") != 1:
                errors.append("format 이 1 이 아님: %r" % m.get("format"))
        for n in names:
            if n.startswith("/") or ".." in n.split("/") or "\\" in n or ":" in n:
                errors.append("위험한 이름: %r" % n)
        got = {n: i for n, i in infos.items() if n != "bookscan_backup.json"}
        for n in sorted(set(expected) - set(got)):
            errors.append("ZIP 에 없음: %s" % n)
        for n in sorted(set(got) - set(expected)):
            errors.append("ZIP 에만 있음: %s" % n)
        for n in sorted(set(expected) & set(got)):
            size, crc = expected[n]
            i = got[n]
            if i.file_size != size:
                errors.append("크기 다름 %s: zip %d, 원본 %d" % (n, i.file_size, size))
            if i.CRC != crc:
                errors.append("CRC 다름 %s: zip %08x, 원본 %08x" % (n, i.CRC, crc))
            if (zlib.crc32(z.read(n)) & 0xFFFFFFFF) != crc:
                errors.append("읽은 내용의 CRC 다름 %s" % n)
        if "bookscan_backup.json" in infos:
            m = json.loads(z.read("bookscan_backup.json").decode("utf-8"))
            doc_ids = {n.split("/")[1] for n in expected}
            if m.get("docCount") != len(doc_ids):
                errors.append("docCount %r != 문서 수 %d" % (m.get("docCount"), len(doc_ids)))

    if errors:
        print("\n".join(errors))
        return 1
    print("OK 항목 %d개, 크기·CRC 모두 일치" % len(expected))
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print("사용: python -I verify_zip.py <백업.zip> <docs 폴더>")
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2]))
