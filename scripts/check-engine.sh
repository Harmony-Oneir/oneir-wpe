#!/usr/bin/env bash
# Этап 5б. Собрать wpe-smoke (tools/wpe-smoke.c) против движка в stage/root.
# Запускается внутри контейнера: ./wpe.sh engine-check
# Запуск на стенде — ./wpe.sh engine-smoke (снаружи контейнера).

set -euo pipefail
. "$REPO/scripts/env.sh"

[ -f "$SYSDIR/lib64/pkgconfig/wpe-webkit-2.0.pc" ] || die "нет движка — сначала ./wpe.sh engine"

OUT=$BUILD/engine-test
mkdir -p "$OUT"
export PKG_CONFIG_SYSROOT_DIR="$STAGE" PKG_CONFIG_LIBDIR="$SYSDIR/lib64/pkgconfig" PKG_CONFIG_PATH=

say "wpe-smoke"
# rpath-link: libWPEWebKit тянет libc++.so.1 и библиотеки из stage — сборщику
# связей надо знать, где их найти, хотя напрямую программа их не зовёт.
"$CLANG" $OH $CFLAGS_COMMON $(pkg-config --cflags wpe-webkit-2.0) $OHLINK \
    -Wl,-rpath-link,"$CXX18/lib" -Wl,-rpath-link,"$SYSDIR/lib64" \
    -o "$OUT/wpe-smoke" "$REPO/tools/wpe-smoke.c" $(pkg-config --libs wpe-webkit-2.0 gio-2.0)
file -b "$OUT/wpe-smoke" | cut -d, -f1-2
llvm-readelf-18 -d "$OUT/wpe-smoke" | awk '/NEEDED/ {gsub(/[][]/, "", $NF); print "    " $NF}'
say "готово: build/engine-test/wpe-smoke. Запуск на стенде: ./wpe.sh engine-smoke"
