# store_test

북스캔의 저장 형식 순수 Dart 코드를 PC에서 시험한다. `flutter test` 는 OpenCV 네이티브 빌드 때문에 PC에서 돌지 않아서 따로 둔다.
대상(앱 `lib/` 에서 복사): `store_codec.dart`, `annotation_geom.dart`, `doc_search.dart`, `text_export.dart`, `docs_snapshot.dart`.

## 실행

```sh
cd tool_tests/store_test
sh sync.sh        # 앱 lib 의 대상 파일을 이 패키지의 lib/ 로 복사 (lib/ 는 저장소에 없다)
dart pub get      # 처음 한 번
dart test
```

앱 `lib/` 이 원본이다. 여기 `lib/` 사본은 고치지 말고 `sync.sh` 로 다시 복사한다.
앱 코드를 바꾼 뒤에는 반드시 `sh sync.sh && dart test` 를 다시 돌린다. doc.json 에 새 필드를 넣었다면 `test/samples.dart` 에 그 필드가 든 견본과 `test/mutants_test.dart` 에 변종을 먼저 더한다.

## 한글 경로 문제가 있을 때 (ASCII 임시 경로로 복사해 실행)

```sh
T=$(mktemp -d)/store_test
cp -r tool_tests/store_test "$T" && rm -rf "$T/.dart_tool"
APP_LIB="$PWD/lib" sh "$T/sync.sh"      # sync.sh 는 APP_LIB 환경변수로 앱 lib 위치를 받는다
cd "$T" && dart pub get && dart test
```

## 내용

| 파일 | 시험 |
|---|---|
| `test/samples.dart` | 합성 견본 doc.json 19종 (주석 든 견본 포함). storage.dart `_save` 형식을 코덱과 따로 손으로 적었다 |
| `test/roundtrip_test.dart` | 견본마다 불러오기, 저장, 다시 불러오기: 모든 필드, 저장 글자, keep 목록 일치. 옛 문서 기본값, mask, 보조 함수 |
| `test/mutants_test.dart` | 문서·페이지·윤곽·서명·OCR 키를 하나씩 빠뜨리거나 바꾼 변종 97개 (주석 키 빠짐·순서·값 변경 포함)가 모두 실패로 잡히는지 (진짜 직렬화는 통과하는 대조 포함) |
| `test/annotation_geom_test.dart` | 주석(손글씨·글자) 좌표: 회전 4방향·영역 자르기·복사본 오차 0.5px 이내(실제 픽셀 이동과 비교), 지우는 규칙, 선 그리기. `APP_LIB` 환경변수로 앱 lib 위치를 받아 cropNorm 식이 그대로인지도 본다 |
| `test/features_test.dart` | 태그 다듬기, 검색 매칭, TXT/DOCX 조립(메모 켬/끔) |
| `test/snapshot_test.dart` | docs_snapshot 사본 만들기·되돌리기 (임시 폴더) |

## 주의

검사를 쓴 쪽이 통과 판정까지 내리지 않는다(CLAUDE.md 5절). 코덱의 키를 일부러 바꾼 복사본으로 돌려 실패가 나는지 가끔 확인한다.

기울기 보정 좌표는 Dart 로 시험할 수 없어(OpenCV) `tools/verify_annotation_geom.py` 가 Python 으로 옮긴 식을 실제 cv2 이미지에서 확인한다.
