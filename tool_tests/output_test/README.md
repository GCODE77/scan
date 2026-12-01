# output_test: 인쇄·워터마크·암호 ZIP·표 묶기·xlsx·명함 분류 시험

순수 Dart 패키지. 한글 경로에서는 dart가 깨지므로 ASCII 임시 경로로 복사해서 돌린다.

```
sh sync.sh                      # 프로젝트 lib/output_calc.dart 를 이 패키지 lib 로 복사
T=/c/Users/yg.kim/AppData/Local/Temp/claude/output_test_run
mkdir -p "$T" && cp -r lib test bin pubspec.yaml verify_zip.py "$T/"
cd "$T" && dart pub get && dart test
```

암호 ZIP 독립 검증 (같은 임시 폴더에서):

```
dart run bin/make_zip.dart out.zip Pass123!
python -I verify_zip.py out.zip Pass123! wrongPass     # 마지막 줄 RESULT PASS
```

archive 4.5.2 의 암호 ZIP 은 WinZip AES 방식이다 (ZipCrypto 아님). Python 표준 zipfile 은 못 풀기 때문에
verify_zip.py 가 순수 Python AES-CTR 해독기를 갖고 있다 (FIPS-197 시험벡터로 자체 점검).
7-Zip 은 AES ZIP 을 푼다. 윈도우 기본 압축 풀기는 AES 를 지원하지 않을 수 있다 (미확인).
