#!/bin/sh
# 프로젝트 lib/erase_ops.dart 의 순수 Dart 구간(<pure-begin>~<pure-end>)을 이 시험 패키지 lib/erase_mask.dart 로 복사한다.
# opencv_dart 는 PC 에서 빌드할 수 없어(Flutter 필요, dartcv4 는 CMake+C++ 컴파일러가 있어야 함) 채우기·그림자 알고리즘은
# 같은 순서로 옮긴 ../../tools/erase_verify.py (numpy+cv2)로 확인한다.
# APP_LIB 환경변수로 프로젝트 lib 위치를 줄 수 있다 (기본: ../../lib).
D="$(cd "$(dirname "$0")" && pwd)"
SRC="${APP_LIB:-$D/../../lib}/erase_ops.dart"
mkdir -p "$D/lib"
{ printf "import 'dart:math' as math;\nimport 'dart:typed_data';\n\n"; sed -n '/<pure-begin>/,/<pure-end>/p' "$SRC" | sed '/<pure-begin>/d;/<pure-end>/d'; } > "$D/lib/erase_mask.dart" || exit 1
grep -q maskStroke "$D/lib/erase_mask.dart" || { echo "pure 구간을 못 찾음"; exit 1; }
echo synced
