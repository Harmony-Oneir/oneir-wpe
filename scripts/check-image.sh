#!/usr/bin/env bash
# Проверка образа: всё ли на месте для следующих этапов.
# Запускается внутри контейнера: ./wpe.sh check

set -uo pipefail
. "$REPO/config.sh"

ok=0; bad=0
pass() { printf '  \033[32mда\033[0m   %s\n' "$*"; ok=$((ok+1)); }
fail() { printf '  \033[31mНЕТ\033[0m  %s\n' "$*"; bad=$((bad+1)); }
ver()  { "$@" 2>&1 | head -1; }

echo "Средства сборки:"
for t in clang-18 clang++-18 ld.lld-18 llvm-ar-18 llvm-ranlib-18 llvm-strip-18 \
         cmake ninja meson make pkg-config autoconf automake libtoolize \
         ruby perl gperf bison flex unifdef nasm xmllint python3 git patch; do
    if command -v "$t" >/dev/null; then
        case "$t" in
            perl)    v=$(perl -e 'printf "perl %vd", $^V') ;;
            unifdef) v=$(unifdef -V 2>&1 | head -1) ;;
            *)       v=$(ver "$t" --version) ;;
        esac
        pass "$t — $v"
    else fail "$t"; fi
done

echo "Утилиты glib для машины сборки:"
for t in glib-compile-resources glib-mkenums glib-genmarshal glib-compile-schemas; do
    command -v "$t" >/dev/null && pass "$t" || fail "$t"
done

echo "clang 18 знает цель $TARGET:"
if echo 'int main(void){return 0;}' | clang-18 --target=$TARGET -x c -c -o /tmp/t.o - 2>/tmp/t.err \
   && file /tmp/t.o | grep -q 'x86-64'; then
    pass "$(file -b /tmp/t.o | cut -d, -f1-2)"
else
    fail "$(head -1 /tmp/t.err)"
fi

echo "Подключённые каталоги:"
[ -w "$REPO" ]                                   && pass "репозиторий $REPO (запись)"      || fail "репозиторий $REPO не доступен на запись"
[ -f "$NDK/sysroot/usr/include/x86_64-linux-ohos/bits/alltypes.h" ] \
                                                 && pass "sysroot: заголовки musl"       || fail "sysroot: нет заголовков musl"
[ -f "$NDK/sysroot/usr/lib/$TARGET/libc.so" ]    && pass "sysroot: libc.so"              || fail "sysroot: нет libc.so"
[ -f "$NDK/sysroot/usr/include/EGL/egl.h" ]      && pass "sysroot: EGL"                  || fail "sysroot: нет EGL/egl.h"
[ -f "$NDK/sysroot/usr/include/native_window/external_window.h" ] \
                                                 && pass "sysroot: native_window"        || fail "sysroot: нет native_window"
ls "$NDK"/llvm/lib/clang/*/lib/$TARGET/libclang_rt.builtins.a >/dev/null 2>&1 \
                                                 && pass "NDK: libclang_rt.builtins.a"   || fail "NDK: нет libclang_rt.builtins.a"
[ -d "$TREE/foundation" ]                        && pass "дерево oneir $TREE (чтение)"   || fail "дерево oneir $TREE не подключено"
[ -d "$REPO/third_party/wpewebkit/Source" ]      && pass "исходники движка"              || fail "нет third_party/wpewebkit"

echo
if [ "$bad" = 0 ]; then
    printf '\033[1;32mВсё на месте (%d проверок).\033[0m\n' "$ok"
else
    printf '\033[1;31mНе хватает: %d из %d.\033[0m\n' "$bad" $((ok+bad))
    exit 1
fi
