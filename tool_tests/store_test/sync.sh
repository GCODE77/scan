#!/bin/sh
# 앱 lib 의 순수 Dart 파일을 이 패키지의 lib 로 복사한다. (앱 lib 이 원본, 여기 사본은 직접 고치지 않는다)
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${APP_LIB:-$HERE/../../lib}"
mkdir -p "$HERE/lib"
for f in store_codec.dart annotation_geom.dart doc_search.dart text_export.dart docs_snapshot.dart translate_text.dart vault_calc.dart; do
  cp "$SRC/$f" "$HERE/lib/$f"
done
echo "synced from $SRC"
