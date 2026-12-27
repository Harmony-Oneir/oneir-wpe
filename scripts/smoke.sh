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
# stage/root/system/lib64 кладутся рядом, в /system ничего не пишется.
DT=$REPO/build/deps-test
SYSDIR=$REPO/stage/root/system

# LANG=C.UTF-8: без него glib считает, что вывод только ASCII, и заменяет
# кириллицу звёздочками.
run_dep() {   # run_dep ИМЯ библиотека…
    local name=$1; shift
    [ -x "$DT/$name" ] || return 0
    for f in "$DT/$name" "$@"; do
        h file send "$(readlink -f "$f")" "$D/$(basename "$f")" >/dev/null
    done
    h shell "chmod 755 $D/$name"
    say "$name"
    h shell "LANG=C.UTF-8 ${SMOKE_ENV:-} LD_LIBRARY_PATH=$D $D/$name"
}

# Ссылки на системные библиотеки под именами, которых в образе oneir нет:
#  libz.so       — zlib есть только как chipset-sdk-sp/libshared_libz.z.so;
#  libEGL.so.1, libGLESv2.so.2 — epoxy ищет EGL/GLES по именам с номером.
# Для укладки движка (этап 8) их надо будет добавить в образ.
h shell "ln -sf /system/lib64/chipset-sdk-sp/libshared_libz.z.so $D/libz.so; \
         ln -sf /system/lib64/libEGL.so $D/libEGL.so.1; \
         ln -sf /system/lib64/libGLESv3.so $D/libGLESv2.so.2"

run_dep hello-glib "$SYSDIR"/lib64/lib{glib,gobject,gio,gmodule}-2.0.so.0 "$SYSDIR"/lib64/libintl.so.8
# EGL «НЕТ» здесь ожидаемо, пока на стенде нет реализации GL (этап 6).
run_dep hello-graphics "$SYSDIR"/lib64/libxkbcommon.so.0 "$SYSDIR"/lib64/libepoxy.so.0

# fontconfig: свои настройки во временном каталоге — шрифты из /system/fonts,
# кэш рядом (в /system писать нельзя и не нужно).
if [ -x "$DT/hello-fonts" ]; then
    fc=$(mktemp)
    cat > "$fc" <<EOF
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<fontconfig>
  <dir>/system/fonts</dir>
  <cachedir>$D/fc-cache</cachedir>
</fontconfig>
EOF
    h file send "$fc" "$D/fonts.conf" >/dev/null
    rm -f "$fc"
    SMOKE_ENV="FONTCONFIG_FILE=$D/fonts.conf" \
    run_dep hello-fonts "$SYSDIR"/lib64/libicu{uc,i18n,data}.so.74 \
        "$SYSDIR"/lib64/libfreetype.so.6 "$SYSDIR"/lib64/libharfbuzz.so.0 "$SYSDIR"/lib64/libfontconfig.so.1
fi

# libsoup + glib-networking: настоящий запрос по HTTPS. Дополнение gio
# (libgioopenssl.so) — из своего каталога, удостоверения — системные
# (/system/etc/ssl/certs/cacert.pem лежит в образе oneir).
if [ -x "$DT/hello-net" ]; then
    h shell "mkdir -p $D/gio-modules"
    h file send "$(readlink -f "$SYSDIR/lib64/gio/modules/libgioopenssl.so")" "$D/gio-modules/libgioopenssl.so" >/dev/null
    SMOKE_ENV="GIO_MODULE_DIR=$D/gio-modules SSL_CERT_FILE=/system/etc/ssl/certs/cacert.pem" \
    run_dep hello-net "$SYSDIR"/lib64/libsoup-3.0.so.0 "$SYSDIR"/lib64/libpsl.so.5
fi

h shell "rm -rf $D" >/dev/null
