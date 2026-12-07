# 구글 플레이 배포 절차 (play_release.md)

플레이판은 GitHub 배포용 APK 와 소스는 같고 빌드 표시만 다르다. 표시는 `--dart-define=PLAY=true` 하나다.

## 플레이판과 GitHub판의 차이

| 항목 | GitHub 배포용 APK | 플레이판 AAB |
|---|---|---|
| 빌드 명령 | `flutter build apk --release --target-platform android-arm64` | `flutter build appbundle --release --dart-define=PLAY=true --target-platform android-arm64` |
| 서명 | debug 키 (이전 릴리스와 같아야 앱 안 업데이트가 덮어씀. 바꾸지 말 것) | 업로드 키 (`android/key.properties` 가 있을 때만) |
| 앱 안 자체 업데이트 (`lib/updater.dart`) | 있음 | 없음. 시작 때 확인, 앱 정보의 업데이트 확인 버튼, 앱 공유 메뉴가 모두 숨겨짐 (`lib/play_build.dart`) |
| REQUEST_INSTALL_PACKAGES 권한 | 있음 | manifest 병합에서 제거 (`android/app/src/play/AndroidManifest.xml`, tools:node="remove") |

`PLAY=true` 인데 `android/key.properties` 가 없으면 빌드가 일부러 실패한다 (debug 키로 만든 AAB 가 플레이에 올라가는 사고를 막기 위해).

## 키 위치 (비밀번호는 여기에 적지 않는다)

* 업로드 keystore: `C:\Users\yg.kim\Documents\프로그램 제작\_비밀\bookscan_upload.jks` (별칭 `upload`, 유효 10000일, PKCS12)
* 비밀번호와 빌드용 설정 원본: 같은 폴더의 `key.properties.txt`
* 이 폴더는 저장소 밖이다. 저장소 안에는 keystore 도 비밀번호도 넣지 않는다. `.gitignore` 에 `android/key.properties`, `*.jks`, `*.keystore` 가 들어 있다.
* 백업 필수: `_비밀` 폴더를 다른 곳(외장 저장장치 등)에도 복사해 둘 것. 플레이 앱 서명(Play App Signing)을 쓰면 업로드 키를 잃어도 구글에 재설정을 요청할 수 있지만, 번거롭다.

## 빌드 방법

한글 경로 때문에 `C:\bookscan_build` 복사본에서 빌드한다 (HANDOFF.md 4절).

1. 소스를 복사본에 반영: `lib`, `pubspec.yaml`, `android/app/build.gradle.kts`, `android/app/src/play/AndroidManifest.xml` (그리고 `android/app/src` 의 바뀐 파일).
2. `_비밀\key.properties.txt` 를 `C:\bookscan_build\android\key.properties` 로 복사한다. 이때 `storeFile=` 줄의 경로 구분자를 `\` 에서 `/` 로 바꾼다 (properties 파일에서 `\` 는 이스케이프 문자). 파일은 BOM 없는 UTF-8 로 저장한다. 복사본 안에만 두고 저장소 `android/` 에는 두지 않는 것이 가장 안전하다 (두더라도 .gitignore 로 추적되지 않음).
3. 빌드 (백그라운드, 한 번에 하나만):
   ```
   cd C:\bookscan_build
   flutter build appbundle --release --dart-define=PLAY=true --target-platform android-arm64
   ```
4. 결과: `C:\bookscan_build\build\app\outputs\bundle\release\app-release.aab`
5. 확인: AAB 는 zip 이다. `base/manifest/AndroidManifest.xml`(protobuf)에 문자열 `REQUEST_INSTALL_PACKAGES` 가 없는지 본다. 서명은 `jarsigner -verify -verbose -certs app-release.aab` 로 인증서 SHA-256 이 업로드 키(`keytool -list -keystore ...jks`)와 같은지 본다.

### 아키텍처 선택 (arm64 만)

플레이는 64비트 지원이 필수이고 32비트(armeabi-v7a)는 의무가 아니다. 이 앱은 `android/app/build.gradle.kts` 의 `packaging.jniLibs.excludes` 로 arm64 외 .so 를 이미 뺐고, 번역 라이브러리 때문에 32비트까지 넣으면 용량이 크게 늘어난다. 그래서 arm64 만 올린다. 대가는 32비트 전용 구형 기기에서 설치되지 않는 것이다 (현재 안드로이드 폰 대부분은 64비트).

## 버전 코드 올리는 법

* `pubspec.yaml` 의 `version: 0.43.2+48` 에서 `+` 뒤 숫자가 versionCode 다. 플레이는 업로드할 때마다 이 숫자가 이전 업로드보다 커야 한다 (같거나 작으면 거부).
* `+` 앞(0.43.2)은 사용자에게 보이는 versionName 이다. 앱 안 업데이트 확인(GitHub판)은 이 값과 GitHub 릴리스 태그를 비교한다.
* GitHub판과 플레이판이 같은 versionCode 를 써도 서로 영향은 없지만, 소스를 한 번 올릴 때는 `+` 숫자를 1 올리는 습관으로 둘이 섞이지 않게 한다.
* 플레이에 이미 올린 숫자는 다시 쓸 수 없다. 거부된 업로드 숫자는 재사용 가능한지 콘솔에서 확인한다.

## 오너가 직접 해야 하는 수동 단계

1. 구글 플레이 개발자 계정 등록 (등록비 일회성 25달러, 본인 확인 포함). 이 앱은 유료 서비스 금지 원칙이 있으니 오너가 비용을 결정한다.
2. 플레이 콘솔에서 새 앱 만들기 (앱 이름 북스캔, 기본 언어 한국어, 앱 유형 앱, 무료).
3. Play App Signing 에 동의 (신규 앱은 기본). 첫 AAB 업로드 때 이 업로드 키(`bookscan_upload.jks`)로 서명된 AAB 를 올린다.
4. 스토어 등록정보 입력: 짧은 설명, 자세한 설명, 아이콘 512, 그래픽 이미지 1024x500, 폰 스크린샷 (초안은 `docs/store_listing.md`, `docs/store_assets/`).
5. 개인정보처리방침 URL 등록 (초안 `docs/privacy.html` 을 공개 주소에 게시해야 함. GitHub Pages 를 쓰면 무료).
6. 앱 콘텐츠 설문: 개인정보 처리방침, 광고 없음, 앱 액세스(로그인 없음), 콘텐츠 등급 설문, 대상 연령, 데이터 보안 섹션(사진·연락처 접근 등 실제 동작대로 답변), 뉴스 앱 아님, 재무 기능 없음 등.
7. 권한 선언: 카메라, 연락처 읽기·쓰기(명함을 연락처로 저장), 지문·얼굴 인증은 설문에서 사용 이유를 설명해야 할 수 있다. 연락처 권한은 심사에서 사유를 요구받기 쉽다.
8. 개인 개발자 계정은 새로 만든 경우, 프로덕션 출시 전에 비공개 테스트(폐쇄형 테스트)를 일정 인원(최소 12명)이 일정 기간(14일) 유지해야 하는 요건이 있을 수 있다. 콘솔의 현재 안내를 확인한다.
9. AAB 를 내부 테스트 또는 비공개 테스트 트랙에 업로드하고 설치해 확인한 뒤 프로덕션으로 승격해 심사 제출.
10. 심사 결과(거절 사유 포함)는 콘솔과 메일로 오니 확인 후 필요하면 소스를 고쳐 버전 코드를 올려 다시 업로드.

## 알려진 한계 (이번 단계에서 확인하지 못한 것)

* 플레이판을 실기기에서 설치·실행해 보지 않았다 (업데이트 관련 화면이 안 보이는지, 나머지 기능이 정상인지).
* 연락처 권한과 ML Kit 모델 다운로드(구글 플레이 서비스)는 플레이 심사에서 질문을 받을 수 있다.
* 소스에는 아직 `ota_update` 플러그인이 의존성으로 남아 있다 (코드는 플레이판에서 호출되지 않고 권한은 제거됨). 2026-12-04 빌드 확인: AAB manifest 에서 REQUEST_INSTALL_PACKAGES 는 빠졌지만, 플러그인이 넣는 `INSTALL_PACKAGES`(시스템 앱 전용 권한, 일반 앱에는 효력 없음)와 `ota_update` 의 InstallResultReceiver 선언은 남아 있다. 플레이 심사에서 문제 삼으면 `play/AndroidManifest.xml` 에 같은 방식으로 tools:node="remove" 를 더하거나 플러그인을 플레이판에서 분리한다.
