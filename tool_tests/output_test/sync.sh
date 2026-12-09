#!/bin/sh
# 프로젝트 lib 의 순수 파일을 이 시험 패키지 lib 로 복사한다.
# APP_LIB 환경변수로 프로젝트 lib 위치를 줄 수 있다 (기본: ../../lib).
D="$(cd "$(dirname "$0")" && pwd)"
SRC="${APP_LIB:-$D/../../lib}"
mkdir -p "$D/lib"
for f in output_calc card_calc layout_calc layout_pdf table_calc xlsx_writer text_export card_parse share_calc edit_calc translate_text edge_snap_calc corner_snap_calc play_build; do cp "$SRC/$f.dart" "$D/lib/$f.dart" || exit 1; done && echo synced
