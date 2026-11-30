#!/bin/sh
# 프로젝트 lib 의 순수 파일을 이 시험 패키지 lib 로 복사한다.
mkdir -p "$(dirname "$0")/lib"
cd "$(dirname "$0")" && for f in output_calc layout_calc layout_pdf; do cp ../../lib/$f.dart lib/$f.dart; done && echo synced
