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
command -v "$HDC" >/dev/null || die "нет $HDC (задайте HDC=/путь/к/hdc)"

h() { "$HDC" -t "$HDC_TARGET" "$@"; }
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

h shell "rm -rf $D" >/dev/null
