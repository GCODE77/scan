# backup_test

북스캔 백업·복원의 순수 Dart 코드(`backup_core.dart`)를 PC에서 시험한다. `flutter test` 가 OpenCV 때문에 PC에서 안 돌아서 따로 둔다.

## 실행

```sh
cd tool_tests/backup_test
sh sync.sh        # 앱 lib 의 backup_core.dart 를 이 패키지의 lib/ 로 복사 (lib/ 는 저장소에 없다)
dart pub get      # 처음 한 번
dart test
```

앱 `lib/` 이 원본이다. 사본은 고치지 말고 `sync.sh` 로 다시 복사한다. Python 대조(`verify_zip.py`)는 `dart test` 안에서 `python -I` 로 자동 실행되고, Python 이 없으면 그 시험만 건너뛴다.

단독으로 ZIP 을 대조하려면:

```sh
python -I verify_zip.py <백업.zip> <docs 폴더>
```

## 한글 경로 문제가 있을 때 (ASCII 임시 경로로 복사해 실행)

```sh
T=$(mktemp -d)/backup_test
cp -r tool_tests/backup_test "$T" && rm -rf "$T/.dart_tool"
APP_LIB="$PWD/lib" sh "$T/sync.sh"
cd "$T" && dart pub get && dart test
```

## 내용 (`test/backup_test.dart`)

이름·id 검사(악성 이름 23종), 백업 파일 목록과 내용 동일, 형식 번호 거부(더 높음, 없음, 숫자 아님, 마커 없음, ZIP 아님), 악성 ZIP 방어(`../`, 절대경로, 역슬래시, 하위 폴더, 드라이브 문자),
가져오기(빈 보관함, 같은 백업 두 번: 건너뛰기와 복사본, ID 바꾸기와 겹침 재시도, 깨진 doc.json), 공간 경계(1.1배), Python zipfile 로 목록·크기·CRC 대조.

## 알아둘 점

- archive 패키지는 ZIP 항목 이름의 역슬래시를 `/` 로 바꿔 읽는다. 그래서 `docs\x\y.txt` 는 `docs/x/y.txt` 로 보이고 문서 폴더 안에 들어간다(밖으로 나가지 않음). `parseEntryName` 의 역슬래시 거부는 함수를 직접 부르는 시험으로 따로 확인한다.
- `hasEnoughSpace(110, 100)` 은 부동소수점(100 * 1.1 = 110.00000000000001) 때문에 false. 1바이트 차이라 무해해서 현재 동작을 시험에 기록해 두었다.
