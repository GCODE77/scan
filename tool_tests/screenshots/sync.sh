#!/bin/sh
# 스토어 스크린샷 만들기. ASCII 임시 폴더로 lib 을 복사해서 돌린다(한글 경로 회피).
# 사용: sh sync.sh            -> 전부
#       sh sync.sh shots_test.dart "shot4"   -> 이름이 맞는 것만
# 결과 PNG 는 docs/store_assets/shots_raw/ 에 저장된다.
SRC="$(cd "$(dirname "$0")/../.." && pwd)"
B=/c/Users/yg.kim/AppData/Local/Temp/claude/scan_shot
mkdir -p "$B/test"
rm -rf "$B/lib" && cp -r "$SRC/lib" "$B/lib"
cp -r "$SRC/assets" "$B/" && cp "$SRC/pubspec.yaml" "$SRC/pubspec.lock" "$SRC/analysis_options.yaml" "$B/"
cp "$SRC/tool_tests/screenshots/"*.dart "$B/test/"
# PC 에는 OpenCV 를 빌드할 C++ 도구가 없다. 화면 그리기에는 필요 없으므로
# dartcv4 의 빌드 훅만 뺀 사본(stub/dartcv4)으로 바꿔 끼운다. (OpenCV 를 실제로 부르는 기능은 못 쓴다)
if [ ! -d "$B/stub/dartcv4/lib" ]; then
  mkdir -p "$B/stub/dartcv4"
  cp -r "$HOME/AppData/Local/Pub/Cache/hosted/pub.dev/dartcv4-2.2.2/lib" "$B/stub/dartcv4/lib"
  printf 'name: dartcv4\nversion: 2.2.2\nenvironment:\n  sdk: ">=3.10.0 <4.0.0"\ndependencies:\n  code_assets: ^1.0.0\n  ffi: ^2.1.4\n  hooks: ">=1.0.0 <3.0.0"\n  logging: ^1.3.0\n' > "$B/stub/dartcv4/pubspec.yaml"
fi
if ! grep -q dependency_overrides "$B/pubspec.yaml"; then
  printf '\ndependency_overrides:\n  dartcv4:\n    path: stub/dartcv4\n' >> "$B/pubspec.yaml"
fi
cd "$B" && SHOT_OUT="$SRC/docs/store_assets/shots_raw" flutter test --dart-define=PLAY=true "test/${1:-shots_test.dart}" ${2:+--plain-name "$2"}
