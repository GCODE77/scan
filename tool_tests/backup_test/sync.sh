#!/bin/sh
# 앱 lib 의 backup_core.dart 를 이 패키지의 lib 로 복사한다. (앱 lib 이 원본, 여기 사본은 직접 고치지 않는다)
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${APP_LIB:-$HERE/../../lib}"
mkdir -p "$HERE/lib"
cp "$SRC/backup_core.dart" "$HERE/lib/backup_core.dart"
echo "synced from $SRC"
