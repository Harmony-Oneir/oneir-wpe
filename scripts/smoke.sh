#!/usr/bin/env bash
# Этап 3г. Запуск «привета» на стенде. Выполняется СНАРУЖИ контейнера,
# на машине, откуда виден стенд: ./wpe.sh smoke
#
# Кладёт hello-c, hello-cxx и libc++ 18 во временный каталог на стенде,
# запускает и убирает за собой. В /system ничего не пишет.

set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/config.sh"

die() { printf '\033[1;31mОШИБКА: %s\033[0m\n' "$*" >&2; exit 1; }
say() { printf '\033[1;36m==> %s\033[0m\n' "$*"; }

OUT=$REPO/build/toolchain-test
CXX18=$REPO/stage/libcxx18
[ -x "$OUT/hello-cxx" ] || die "нет build/toolchain-test/hello-cxx — сначала ./wpe.sh toolchain-check"
# Относительные пути — от дерева oneir: так они заданы в окружении для дерева.
case "$HDC" in /*) ;; */*) HDC=$TREE/$HDC ;; esac
command -v "$HDC" >/dev/null || die "нет hdc: $HDC (задайте HDC=/путь/к/hdc)"

# Библиотеки для hdc из дерева: LIBS — список через «:», пути от TREE.
HDC_LIBS=""
IFS=: read -r -a _libs <<< "${LIBS:-}"
for l in ${_libs[@]+"${_libs[@]}"}; do
    [ -n "$l" ] || continue
    case "$l" in /*) ;; *) l=$TREE/$l ;; esac
    HDC_LIBS=${HDC_LIBS:+$HDC_LIBS:}$l
done

h() { LD_LIBRARY_PATH=${HDC_LIBS}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH} "$HDC" -t "$HDC_TARGET" "$@"; }
D=/data/local/tmp/oneir-wpe-smoke

say "стенд $HDC_TARGET"
h shell "rm -rf $D; mkdir -p $D" >/dev/null
for f in "$OUT/hello-c" "$OUT/hello-cxx" \
         "$CXX18"/lib/libc++.so.1 "$CXX18"/lib/libc++abi.so.1 "$CXX18"/lib/libunwind.so.1; do
    # hdc кладёт файл по ссылке как есть — берём настоящий файл под нужным именем.
    h file send "$(readlink -f "$f")" "$D/$(basename "$f")" >/dev/null
done
h shell "chmod 755 $D/hello-c $D/hello-cxx"

say "hello-c"
h shell "$D/hello-c"
say "hello-cxx"
h shell "LD_LIBRARY_PATH=$D $D/hello-cxx"

# Проверки зависимостей (этап 4), если собраны: программы и библиотеки из
# stage/root/system/lib64 рядом, без записи в /system.
DT=$REPO/build/deps-test
SYSDIR=$REPO/stage/root/system
if [ -x "$DT/hello-glib" ]; then
    for f in "$DT/hello-glib" "$SYSDIR"/lib64/lib{glib,gobject,gio,gmodule}-2.0.so.0 "$SYSDIR"/lib64/libintl.so.8; do
        h file send "$(readlink -f "$f")" "$D/$(basename "$f")" >/dev/null
    done
    # gio тянет libz.so. В образе oneir zlib лежит только как
    # chipset-sdk-sp/libshared_libz.z.so, ссылки libz.so нет — даём её здесь.
    # Для укладки движка (этап 8) ссылку надо будет добавить в образ.
    h shell "ln -sf /system/lib64/chipset-sdk-sp/libshared_libz.z.so $D/libz.so"
    h shell "chmod 755 $D/hello-glib"
    say "hello-glib"
    h shell "LD_LIBRARY_PATH=$D $D/hello-glib"
fi

h shell "rm -rf $D" >/dev/null
