# 북스캔 — 세션 핸드오프

- 최종 갱신: 2026-11-02
- 배포된 최신: **v0.38.0** (https://github.com/GCODE77/scan/releases/latest) — 2026-11-03 배포
- 저작권: © 2026 GLORY KIM
- 저장소: GCODE77/scan (main). 앱은 이 저장소의 최신 릴리스를 확인해 스스로 업데이트한다.

## 1. 무엇을 만드는 앱인가

휴대폰 카메라로 책·문서를 찍으면 스캐너로 스캔한 것처럼 반듯하게 펴서 PDF 등으로 저장하는 **안드로이드 앱**(Flutter). 모든 처리는 기기 안(오프라인). 사용자 본인이 쓰는 개인 앱이라 "클릭 수 줄이기", "눈에 보이는 결과 품질"이 최우선.

## 2. 파일 구조 (`lib/`)

| 파일 | 역할 |
|---|---|
| `main.dart` | 보관함(문서 목록·폴더·검색·선택 삭제), 앱 정보, 업데이트 확인 진입 |
| `document_screen.dart` | 문서 하나: 페이지 격자, 선택·순서 바꾸기, **저장/공유 호출**, OCR 큐, `_scan()` |
| `camera_screen.dart` | 연속 촬영, 실시간 윤곽, 자동 셔터, **흐림 경고**(`sharpness`) |
| `editor_screen.dart` | 편집: 필터·강도, 회전, 윤곽 수정, **영역 자르기**, **배경 제거**, **추가하기**, 다시 찍기, 자동 정리, **빛반사 제거·기울기 보정**, 서명, 되돌리기(스냅샷 20개) |
| `rect_crop_screen.dart` | **영역 자르기** 화면(사각형 8손잡이·비율 바로가기, 자르기/복사본으로 추가) |
| `crop_screen.dart` | **윤곽 수정**(점 8개) + 자석(모서리·변) |
| `scanner.dart` | OpenCV 엔진 전부: 검출, 펴기(`_dewarp`), 필터(`_applyMode`), 자석, 자동 정리, 빛반사, 기울기, 선명도, 긴 사진 |
| `save_sheet.dart` | 저장 시트(형식 6종 다중 선택, ZIP, 프리셋), `runSave`, PDF/DOCX 생성, 공유 시트 |
| `table_calc.dart`·`xlsx_writer.dart` | v0.39.0 순수: OCR 줄 상자를 행(세로 겹침)·열(가로 투영 빈 틈)로 묶어 셀 표로 / 셀 표를 xlsx(ZIP+XML, inlineStr, 페이지마다 시트)로. 시험은 `tool_tests/output_test` |
| `doc_search.dart`·`text_export.dart` | 순수: 태그 다듬기·검색 매칭 / TXT·DOCX 조립(메모 포함). 화면은 `doc_notes_screen.dart` |
| `annotation_geom.dart`·`annotate_screen.dart` | 주석(M3): 편 이미지 기준 0~1 좌표 레이어 `annotations`(서명 stamps 와 별개), 좌표 변환(회전·영역 자르기·복사본·기울기)과 선 그리기(순수 Dart). 글자 상자 그림은 `ann_<페이지id>_<n>.png`(keep 포함, 백업 자동 포함). 윤곽 다시 펴기 시 확인 후 지움 |
| `store_codec.dart` | **doc.json 직렬화·keep(남길 파일) 계산 순수 함수.** Store의 save/load/setFolder/shrinkOriginals가 모두 이것을 쓴다. **모르는 키는 버리므로 새 필드는 반드시 여기에 먼저 추가**하고 왕복 검사에 견본을 더할 것. 시험: `%TEMP%/claude/store_test` 에서 `sh sync.sh && dart test`(73개, 합성 견본 12종) |
| `docs_snapshot.dart`·`pre_update_guard.dart` | v0.30.0 첫 실행 보호 복사(docs_before_v030), 앱 정보의 버전 글자 길게 누르기로 되돌리기. 다음 릴리스에서 지울 예정 |
| `backup_core.dart` | 백업 ZIP 순수 로직(파일 목록, 형식 번호 `bookscan_backup.json` format 1, ID 바꾸기, 경로 탈출 방어). PC 테스트: `%TEMP%/claude/backup_test` 에서 `sh sync.sh && dart test` |
| `backup.dart` | 백업 만들기·가져오기 화면, Isolate 스트림 ZIP, 채널 `bookscan/backup`(MainActivity.kt: 저장 창 스트림 쓰기, 열기 창 복사, 남은 공간) |
| `gallery_import.dart` | 갤러리에서 골라 자동 인식까지 한 뒤 페이지 목록 반환(`pickAndScan`) |
| `ocr.dart` | ML Kit OCR + `ScanPage` 모델(`flat`=편 원본, `jpg`=필터·회전 적용본) |
| `storage.dart` | 보관함 저장(`docs/<id>/doc.json` + 사진 파일), 윤곽 직렬화, 원본 줄이기 |
| `pdf_crypt.dart` | PDF 암호(RC4 40/128 호환 방식) |
| `signature.dart` | 서명 만들기·위치 잡기 |
| `updater.dart` | GitHub 최신 릴리스 확인 → 앱 안 설치(`ota_update`), 실패 시 웹 안내 |

## 3. 핵심 설계 (되돌리지 말 것)

1. **윤곽 모델 `PageShape`**: 위·아래 가장자리를 조절점 7개(`kPts`)의 Catmull-Rom 곡선으로, **좌우 변은 위·아래 모서리를 잇는 직선 + 가운데 휨 벡터(`leftBow`/`rightBow`)의 포물선**으로 표현. 펴기(`_dewarp`)는 격자 안쪽 점에 `bow*(4v(1-v))`를 더해 같이 휜다. 양면(spread)이면 제본선 쪽 변은 휘지 않는다. 저장 JSON에 `leftBow`/`rightBow`는 있을 때만 기록(없으면 0 → 옛 문서 호환).
2. **자석 두 겹**: ① `snapCorners`(L자 모서리 + 종이 색 + 흰 종이 3방식 투표, 놓은 곳 대각선 6% 안에서만) ② `snapEdgePoints`(v0.25.1에서 재작성): 변 위의 점마다 법선 방향 **Lab 색차**(밝기 절반 반영) 프로파일에서 경계 후보를 찾되, **경계 뒤가 계속 다른 색**이어야 인정(본문 글자 줄·접힌 선은 뒤에 종이가 다시 나와 탈락)하고 후보 중 **가장 바깥쪽의 뚜렷한 것**(최대 색차의 45% 이상)을 고른다. 점들은 RANSAC으로 모델에 맞춘다: 곡선(이차, 5점 중 4점이 6px 이내 + 휨이 변 길이의 8% 이내일 때만) → 직선(기울기 허용) → 일관성 없으면 **손대지 않음**. 모서리 자석 ①은 `_paperModel`을 쓴다.
   - **교훈(v0.25.0 실패 사례)**: 영수증 사진에서 종이-책상 밝기 차가 작고(L 182 vs 160) 색 차이(Lab b −5 vs +6)가 더 컸다. 이전 버전은 밝기 위주+가까운 경계 우선이라 대비가 센 **본문 마지막 글자 줄**에 붙어 아래 변이 W자로 휘었다. `tools/verify_snap_v3_real_receipt.py`가 이 사진 조건(윤곽 오버레이가 어둡게 덮은 스크린샷을 복원해서 사용)을 재현한다. **윤곽 화면 스크린샷은 바깥쪽이 54% 어둡게 덮여 있어 그대로 분석하면 안 됨** — 어둡게 덮인 영역을 /0.46으로 복원할 것. 자석 켬/끔 버튼이 둘 다 제어.
3. **OpenCV 모듈은 core·imgproc·imgcodecs만.** `photo`(inpaint 등)는 이 앱 빌드에 **없다**(호출하면 런타임에 symbol not found). 빛반사는 정규화 흐림(반사 아닌 곳의 색만 번지게)으로 직접 메운다. photo를 쓰려면 `pubspec.yaml`에 `hooks: user_defines: dartcv4: include_modules: [photo]`가 필요하고 OpenCV를 다시 빌드해야 함.
4. **빛반사 감지**: 전체 60번째 백분위 + 28 이상 밝고 채도 낮은 덩어리(면적 0.06%~50%), 글씨(주변보다 한참 어두운 점)는 덮어쓰지 않음. 종이가 이미 하얗(임계 ≥255)면 포기.
5. **저장은 "형식 집합"**: `SaveOptions.formats`(Set). 사진류(jpg·png·긴사진)는 갤러리 BookScan 앨범, PDF·TXT·DOCX·ZIP은 시스템 저장 창(파일마다 한 번씩). 공유는 한 번에 묶어서. 암호·워터마크는 프리셋에 저장하지 않음. OCR이 필요한 형식(txt·docx·검색 PDF)은 저장 전에 OCR 완료를 기다림.
6. **갤러리 불러오기는 카메라를 거치지 않는다**(`pickAndScan` → 바로 편집 화면). 편집 화면 "추가하기"는 현재 페이지 뒤에 삽입하고 `_push()`로 되돌리기 가능.
8. **배경 제거**(v0.26.0: ML Kit이 모델 다운로드 중이면 4초 간격 8회 재시도, 안 되거나 대상을 못 찾으면 GrabCut으로 대체, 둘 다 실패하면 그 페이지는 그대로): ML Kit `google_mlkit_subject_segmentation`(온디바이스, 첫 사용 때 모델 다운로드 가능). 확신도 마스크 → `buildCutMask`(원본 크기 PNG) → `ScanPage.cutMask`. `render()`가 마스크 밖을 흰색으로 칠하고(`applyCut`), **PNG 내보내기만 투명 배경**(`cutoutPng`), JPG·PDF는 흰 배경. 마스크는 편 이미지 방향 기준이라 회전은 `quarterTurns`로 같이 돌리고, 기울기 보정(`rotateMask`)·영역 자르기(`cropNorm`)도 마스크에 같이 적용. 저장은 `mask_<id>.png`. 윤곽 수정(재펴기)으로 새 페이지가 만들어지면 마스크는 사라짐.
9. **영역 자르기**는 화면(회전 반영)에서 고른 영역을 `_toFlatRect`로 편 이미지 좌표로 바꿔 자른다(Python으로 4방향 검증). 서명 위치는 어긋나므로 자르면 지운다. '복사본으로 추가'는 자른 이미지를 새 `Detection`의 원본으로 삼아 원래 페이지와 윤곽 그룹이 섞이지 않게 한다.
7. `ScanPage.render()`는 `ocr`을 비운다(좌표가 바뀌므로). 편 이미지를 직접 고치는 작업(`_fixFlat`)은 `p.flat` 교체 후 `render()`.

## 4. 빌드·배포 (함정 많음 — 꼭 읽기)

- **프로젝트 경로에 한글이 있으면 Gradle이 빌드를 거부**한다(`non-ASCII characters`). 반드시 ASCII 경로 복사본에서 빌드:
  ```
  B=C:/Users/yg.kim/AppData/Local/Temp/claude/scan_build
  cp -r lib assets android test pubspec.yaml pubspec.lock analysis_options.yaml .metadata $B/   # 최초 1회 전체, 이후 lib·pubspec만
  cd $B && flutter build apk --release --target-platform android-arm64
  ```
  빌드는 **오래 걸린다(12분~1시간 넘게)**. 결과: `$B/build/app/outputs/flutter-apk/app-release.apk`. 백그라운드로 돌리고 알림 대기. 알림의 exit code는 래퍼 값일 수 있으니 **로그의 `EXIT`와 APK 날짜를 직접 확인**.
- `flutter analyze`는 한글 경로에서 분석 서버가 죽는다 → ASCII 복사본(`.../scan_chk`)에서 `dart analyze lib` 사용.
- PC에서 OpenCV 네이티브 테스트는 불가(Visual Studio C++ 도구 없음). 알고리즘은 Python OpenCV로 옮겨 검증(`tools/verify_*.py`, 실행 시 `PYTHONIOENCODING=utf-8`).
- 서명은 debug 키(이전 릴리스와 동일해야 앱 안 업데이트가 덮어쓰기로 설치됨 — **서명 방식을 바꾸지 말 것**).
- **배포 절차**: ① `pubspec.yaml` 버전 올림(앱은 태그 `vX.Y.Z`가 현재보다 높을 때 알림) ② README·이 문서 갱신 ③ APK를 `BookScan.apk` 이름으로 복사 ④ `git add -A && git commit && git push origin HEAD` ⑤ `gh release create vX.Y.Z BookScan.apk --repo GCODE77/scan --title "..." --notes-file notes.md` (노트가 앱 업데이트 창에 그대로 보임) ⑥ 프로젝트 루트 `BookScan.apk`도 최신으로 복사(.gitignore에 `*.apk`).
- 한글이 섞인 코드 수정은 Python 치환보다 **Edit 도구**가 안전(유니코드·개행 불일치로 한 번 깨졌음). CRLF/LF 혼재 파일이 있으니 치환 시 개행 유지.

## 5. 검증 상태

| 항목 | 상태 |
|---|---|
| 정적 분석(`dart analyze`) | v0.24.0까지 통과 |
| 빛반사·기울기·선명도 알고리즘 | Python 이식 검증 완료 (기울기 2~5° 정확, 반사 비율 감지·글씨 보존, 흐림 구분) |
| 변 자석(`snapEdgePoints` v3) | Python 이식 검증: 합성 4종(책상·타일·색 종이·밝은 바닥) 47px→~1px, 실제 영수증 사진(v0.25.0 실패 사례)에서 아래·위 변이 종이 끝에 정확히 붙음. Dart 이식분은 PC 실행 불가(분석·공식 수치 검증만) |
| 독립 코드 검토(서브에이전트) | v0.26.0 직전에 12건 보고 → 코드로 확인된 항목 수정. 미수정: 기울기 보정 후 서명 ±6° 어긋남, 긴 사진 대용량 메모리 |
| **폰 실기기 테스트** | **v0.23.0, v0.24.0 모두 미실시** — 아래 체크리스트로 확인 필요 |

실기기 확인 체크리스트: 저장 시트에서 형식 여러 개(PDF+JPG+DOCX)·ZIP·프리셋 기억 / 긴 사진 / 빛반사 제거(실제 책 사진에서 민감도) / 기울기 보정 / 흐림 경고 임계값(40) / **배경 제거(영수증·명함·물건: 경계 품질, 첫 실행 모델 다운로드 안내, PNG 투명 저장)** / **영역 자르기(회전한 페이지, 복사본, 비율 바로가기)** / 윤곽 수정 8점(좌우 중간점 끌기→펴진 결과) / 변 자석이 엉뚱한 선(글씨·타일 줄눈)에 붙지 않는지 / 갤러리 가져오기→바로 편집 / 편집 "추가하기"+되돌리기 / 옛 문서(윤곽에 bow 없음) 열림.

## 6. 현재 상태와 다음 할 일

- **v0.42.0 (배포)**: 계획 14단계 공유로 받기. 매니페스트 SEND·SEND_MULTIPLE image/*, MainActivity.kt 채널 `bookscan/share`(getInitial / 'shared' 밀어주기, content:// → cache/shared_in 복사, intent 비움), `gallery_import.dart` 를 `pickAndScan`+`scanPaths` 로 분리, main.dart `_openShared`(편집 중이면 위에 새 문서 화면을 쌓음, 공유 문서는 locked=false), 순수 `share_calc.dart`(시험 output_test). 한계: Kotlin·화면 빌드·실기기 미검증, 비밀폴더 화면에서 받으면 새 문서는 닫은 뒤 목록에 보임.
- **v0.43.0 (배포)**: 15단계 오너 소감 반영. 새 파일 erase_ops.dart(채우기·자석·그림자, 순수 마스크 구간은 tool_tests/erase_test), erase_screen.dart, rotate_screen.dart, watermark_screen.dart(서명 Stamp로 얹음), edit_calc.dart. card_parse에 prepareCardLines·buildVCard, ContactsBridge 권한·계정 없음 대체. translate 59개 언어. main.dart `_VaultVeil` 가림막(배경 갈 때 화면 안 닫음), camera 나가기 확인, output_calc safeFileName·friendlyIoMessage. 한계: 지우개 Dart 코드 PC 미실행, 폰 미검증.
- **v0.43.1 (배포)**: 변 자석을 edge_snap_calc.dart chooseBow로(모서리를 지나는 휨 하나, 다수 일치 60%, 뚜렷한 후보 70%, 휨 작으면 직선). crop_screen "자석 전으로" 칩, 자석 끄면 자동 인식도 자석 없음. 재현 tools/verify_snap_menu_table.py. 모서리 자석은 그대로.
- **v0.41.0 (구현 완료, 빌드·배포 전)**: 계획 13단계 명함 → 연락처. 순수 `card_parse.dart`(OCR 줄 → 이름·회사·부서·직책·휴대폰·전화·팩스·메일·주소·웹, `CardLine`/`CardItem`/`parseCard`, 한 줄 다중 번호 분리, `normalizeKrPhone`), 화면 `card_screen.dart`(칸 입력, 사진 위 줄 배정·탭으로 칸 바꾸기, 계정 체크·명함 사진 체크, 지난 체크는 `card_prefs.json`), `contacts_service.dart`(채널 래퍼), 네이티브 `ContactsBridge.kt`(채널 `bookscan/contacts`: hasPermission·requestPermission·listAccounts·insert·insertIntent, 계정 종류는 기기가 알려 주는 값 사용). 권한은 저장 누를 때 요청, 거절 시 한국어 안내 + 연락처 앱으로 넘기기. 진입은 편집 화면 ⋮ '명함을 연락처로'(여러 장이면 차례로). 시험 `tool_tests/output_test/test/card_parse_test.dart`(합성 명함 20장). 한계: 합성 명함은 같은 사람이 짠 것이라 실제 명함 정답률은 미검증, 세로 명함·번호 앞 꼬리표가 다른 줄에 있는 경우·국외 번호 미지원, Kotlin·화면은 빌드·실기기 미검증.
- **v0.40.0 (구현 완료, 빌드·배포 전)**: 계획 11단계 비밀폴더(Q2 `local_auth` 3.0.2 + `local_auth_android` 직접 의존, Q7 포함+암호 필수, Q11 확인만, Q14 숨기기·잠금까지). doc.json `locked`(true일 때만, store_codec.dart 에 먼저 추가), 순수 `vault_calc.dart`(목록·폴더 칩·검색 거르기, 백업 암호 필요 판정), `vault_auth.dart`(인증·한국어 안내·FLAG_SECURE 채널 `bookscan/secure`·`external()`). 화면은 `_all`(전체)과 `_docs`(getter, 거른 목록)를 구분: 목록·칩·태그·검색·선택은 모두 `_docs`에서 시작. MainActivity 는 FlutterFragmentActivity, 매니페스트 USE_BIOMETRIC, **LaunchTheme 부모를 AppCompat 으로 바꿈**(values·values-night, Android 8 이하 크래시 방지, 빌드가 깨지면 이 둘을 원래 `@android:style/Theme.Light.NoTitleBar`·`Theme.Black.NoTitleBar` 로). 백업: 잠긴 문서가 있으면 인증→암호(2회 입력)→AES 암호 ZIP(`writeBackupZip(password:)`), 가져오기는 암호 물음(`BackupPasswordException`). 사진 고르기·저장·공유·인쇄 창은 `VaultAuth.external`로 감싸 배경 이동 잠금에서 제외. 한계: 파일 암호화 없음(thumb.jpg 등은 앱 전용 폴더 격리에 의존), 비밀폴더 안에서는 선택 백업 버튼 없음(보통 화면의 '백업 파일 만들기' 사용), 외부 창을 `external`로 감싸지 않은 곳(카메라 권한창 등)에서는 배경 이동으로 잠김, 실기기 미검증. 시험: store_test 220, backup_test 23(암호 ZIP 포함), output_test 50.

- **v0.39.0 (구현 완료, 빌드·배포 전)**: 계획 10단계 표 → Excel. 저장 형식 'Excel(표)'(`SaveFormat.xlsx`), OCR 안 된 페이지는 빈 시트, 안내 "단순한 표만 잘 됩니다". 괘선 보정 없음(글자 위치만 사용). output_test 50개 통과(table_calc 9, xlsx_writer 7 추가), dart analyze 오류 0. 한계: 병합 셀·괘선 없는 표·많이 기울어진 표·여러 칸을 한 줄로 묶어 읽은 OCR은 틀어짐. 실제 폰 OCR 결과로는 미검증.

- **v0.38.0 (배포 완료)**: 계획 9단계 번역(google_mlkit_translation 0.15.1, 온디바이스, 모델 약 30MB 필요할 때 받기, Q6 변경: 모바일 데이터 허용). 텍스트 추출 시트 '번역', 보관함 ⋮ '번역 언어'(모델 목록·삭제). 묶기는 순수 `translate_text.dart`(store_test 에 15개). **APK 함정**: 번역 AAR 이 x86_64·armeabi-v7a·arm64 .so 를 모두 넣어 103MB가 됐음. `ndk.abiFilters` 는 Flutter 설정에 덮여 무효라 `android/app/build.gradle.kts` 의 `packaging.jniLibs.excludes` 로 arm64 외 제거 → 67.2MB(이전 버전들도 쓰지 않는 다른 CPU용 .so 18.7MB를 싣고 있었음). APK 70,476,822바이트.
- v0.37.0 (배포 완료): 계획 8단계 다국어 OCR(Q5 변경: 중국어·일본어·데바나가리). **모델은 APK에 묶지 않음**(오너 요청): play-services-mlkit-text-recognition-chinese/japanese/devanagari 16.0.1 + ModuleInstallClient(채널 bookscan/ocr_modules, OcrModules.kt). 한국어는 묶음 그대로(기본 경로 불변). 보관함 ⋮ 'OCR 언어 추가', 문서별 ocrLang(ko 아니면만 기록). APK +17KB(72,562,370바이트). 테스트 빈틈: store_codec.dart 의 DocHeader(목록 머리글) ocrLang 읽기는 왕복 테스트가 안 잡음(목록 표시용, 저장 무관).
- v0.36.0 (배포 완료): 계획 7단계 모자이크(Q3 가: 원본 교체). 모자이크하면 그 페이지(와 같은 원본을 쓰던 양면 짝)의 원본을 모자이크된 편 이미지로 새 Detection 으로 바꿔 옛 src_ 가 keep 에서 빠져 지워짐, rawFlat 도 같은 영역 굽기. Q11: 안드로이드 자동 백업 끔(allowBackup·fullBackupContent=false, res/xml/data_extraction_rules.xml). `tools/verify_mosaic.py`, store_test 179+1 skip. 편집 화면 안에서는 저장하지 않으므로 되돌리기 스냅샷의 옛 원본은 안전. APK 72,545,023바이트.
- v0.35.0 (배포 완료): 계획 6단계 주석. store_test 176+1 skip(변종 97개), 기울기 좌표 최대 0.42px(`tools/verify_annotation_geom.py`). 한계: 기존 주석 개별 수정 불가, 글자 상자는 그림만 저장. APK 72,544,279바이트.
- v0.34.0 (배포 완료): 추가 5-2단계(오너 요청). 편집 도구 '워터마크 지우기'(`removeWatermarkPage`: 종이보다 연한 층만, 진한 글씨 보호, 첫 사용 책임 안내 wm_notice_seen)와 '물결무늬 지우기'(`removeMoirePage`: DFT 주기 피크 노치, 피크 40개 넘으면 손대지 않음). Python 이식 합성 시험 `tools/verify_watermark_moire.py`(numpy가 사용자 site-packages 라 `python -I` 로는 안 돎). 임계값은 합성 기준이라 실제 사진에서 조정 필요 가능. 이후 계획 단계 버전은 하나씩 밀림(6단계=v0.35.0…). APK 72,478,487바이트.
- v0.33.0 (배포 완료): 계획 5단계. 저장 시트 '배치'(기본/콜라주 2·4·6·9장/ID 카드 85.6×54mm). 순수 좌표 `layout_calc.dart`, PDF `layout_pdf.dart`, JPG `layout_render.dart`. output_test 34개, ID 카드 PDF 실측 오차 0.000mm. 알려진 약점: measure_pdf.py 의 콜라주 장수 검사가 잘못된 N 에도 PASS(좌표는 단위 테스트로 검사). APK 72,478,219바이트.
- v0.32.0 (배포 완료): 계획 4단계. 인쇄(printing 5.15.1, 저장 시트 설정 따름·암호 제외), 사진 워터마크(JPG·PNG·긴 사진, 끄면 출력 동일), 암호 ZIP(WinZip AES-256, 윈도우 기본 해제 미확인). APK 72,347,151바이트.
- **PC 테스트는 프로젝트 안 `tool_tests/`(store_test 129, backup_test 19, output_test)에 영구 보관**. 임시 폴더에 두었다가 2026-12-01 정리로 사라진 적 있음. **빌드 복사본은 `C:ookscan_build`**(로그 `build.log` 그 안), 분석은 `%TEMP%/claude/scan_chk`(지워지면 다시 만들기).
- v0.31.0 (배포 완료): 계획 3단계. 태그(DocData.tags), 문서·페이지 메모(memo, 있을 때만 기록), 본문 검색(Store.list가 OCR 글자를 이어 붙여 보관), 검색 결과에서 선택 모드, '지금 인식'. store_test 110개(견본 15종). APK 72,281,243바이트.
- v0.30.0 (배포 완료): 계획 2단계. 저장 코드 직렬화 분리(동작 변화 없음, 합성 견본 12종 문자열 일치), setFolder·shrinkOriginals도 저장 줄·바꿔치기 쓰기, 첫 실행 보호 복사. 실제 문서 견본 없이 진행(오너 지시). 파일 입출력은 PC 시험 불가, 폰 확인 필요. APK 72,215,535바이트(v0.29.0과 같은 크기, libapp.so 해시는 다름).
- v0.29.0 (배포 완료): 고급 기능 계획(docs/plan.md, 오너 승인 2026-11-16) 1단계 백업·복원. 저장 코드(storage.dart)는 손대지 않음. APK 72,215,535바이트(+1.36MB, 원인 미확인: 빌드 복사본을 새로 만든 뒤 첫 빌드). 다음은 2단계 v0.30.0 저장 구조 정리·왕복 검사(오너의 실제 문서 백업 견본 필요).
- v0.28.0 (배포 완료): **저장 시트 예상 용량**(형식 카드·화질 버튼별 합계·선택 합계). `probeSizes`(중간 크기 페이지 1장을 화질 3단계로 실제 인코딩, PNG는 원해상도 조각 3곳으로 어림) + `_SizeEstimate`(페이지별 줄인 뒤 픽셀 수 × 내용 복잡도=원본 JPG 바이트/픽셀로 확장, 크기는 `_jpegSize`로 JPEG 헤더에서 읽음). TXT·DOCX는 OCR 글자로 정확히, PDF는 사진+약 12KB+쪽당 1.5KB(글꼴 부분 내장 실측). `tools/verify_size_estimate.py`로 8페이지 시험: JPG ±3%, PNG −5~−11%. **교훈: 원본 JPG 바이트에만 비례시키면 표준 화질(줄임)에서 +36% 틀린다.**
- v0.27.0 (배포 완료): **앱 공유하기**(보관함 ⋮ 메뉴·앱 정보 → 소개 문구+받는 링크 `kAppLink`를 공유 창으로, `Updater.shareApp`). 받는 사람이 링크로 APK를 받으려면 저장소가 public이어야 함.
- v0.26.0 (배포 완료): 윤곽 수정 두 손가락 확대·이동(상대 이동 드래그), 손잡이 크기 축소, 편집 화면 두 손가락 확대(`_ZoomPage`), 배경 제거 보강(ML Kit 모델 다운로드 대기 재시도·읽을 수 있는 오류·**GrabCut 대체 `grabCutMask`**·매니페스트 `DEPENDENCIES`), 독립 코드 검토로 찾은 버그 수정(확대 상태 굳음, rawFlat 불일치, 일괄 작업 중 삭제, 자석 경합, ZIP 안내 불일치 등), 투명 PNG 흰 띠 완화
- v0.25.1 (배포 완료): 변 자석 재작성(위 교훈), 윤곽 수정 손잡이 색 구분(모서리=파랑, 변 가운데=분홍)
- v0.25.0 (배포 완료): 영역 자르기 + AI 배경 제거. 빌드 8분. **ML Kit 배경 제거는 폰에서만 동작 확인 가능 — 미검증**.
- v0.24.0 (배포 완료): 윤곽 8점(좌우 변 중간점) + 변 자석 + 갤러리→편집 직행 + 편집 "추가하기". 빌드는 12분 정도 걸렸음.
- 미구현 아이디어: Drive/OneDrive 직접 업로드(OAuth 필요 — 지금은 공유 시트로 대체), 변 자석이 여러 후보 중 고르는 UI, 흐림 임계값 사용자 조절, 페이지 격자의 흐림 표시.
- 사용자 선호: 답은 한국어. 동선(클릭 수)을 줄이는 제안을 환영. "최종본은 배포" = 릴리스까지 올리는 것.
