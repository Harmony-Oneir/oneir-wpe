#!/usr/bin/env bash
# Этап 4. Зависимости движка в stage/root/system.
# Запускается внутри контейнера:
#
#   ./wpe.sh deps              все группы по порядку
#   ./wpe.sh deps base         одна группа
#   ./wpe.sh deps glib         одна библиотека (и только она)
#
# Группы совпадают с sources.list. Порядок важен: каждая следующая
# опирается на предыдущие.

set -euo pipefail
. "$REPO/scripts/env.sh"
. "$REPO/scripts/build-lib.sh"

mkdir -p "$SYSDIR/lib64/pkgconfig" "$SYSDIR/include"

# ==============================================================================
#  base: описание zlib, libffi, pcre2, glib
# ==============================================================================

b_zlib_pc() {
    # zlib не собираем: libz.so и zlib.h есть в пакете разработчика. Но
    # описания для pkg-config там нет, а libpng, freetype, libsoup, WebKit
    # спрашивают именно его. Пишем своё. Путей в нём нет: заголовок и
    # библиотека лежат в sysroot, компилятор находит их сам.
    local ver
    ver=$(sed -n 's/^#define ZLIB_VERSION "\(.*\)"/\1/p' "$SYSROOT/usr/include/zlib.h")
    [ -n "$ver" ] || die "не найдена версия zlib в $SYSROOT/usr/include/zlib.h"
    cat > "$SYSDIR/lib64/pkgconfig/zlib.pc" <<EOF
# Порождено scripts/deps.sh: zlib из пакета разработчика OpenHarmony.
Name: zlib
Description: zlib из пакета разработчика OpenHarmony
Version: $ver
Libs: -lz
Cflags:
EOF
}

b_libffi() {
    autotools libffi --disable-shared --enable-static --disable-docs
}

b_pcre2() {
    autotools pcre2 --disable-shared --enable-static --enable-unicode \
        --disable-pcre2grep-libz --disable-pcre2grep-libbz2 --disable-pcre2test-libreadline
}

b_proxy_libintl() {
    # Заглушка libintl, которую glib берёт подпроектом при -Dnls=disabled
    # (в musl OpenHarmony своей нет). Отдельно не собирается — её кладём
    # в subprojects/ рабочей копии glib, см. b_glib.
    :
}

b_glib() {
    local src; src=$(lib_src glib)
    # Подпроект proxy-libintl: в выпуске glib лежит только .wrap со ссылкой
    # на git. Подкладываем свою копию из third_party, чтобы meson не ходил
    # в сеть. Рабочая копия glib — не в git, так что это её не портит.
    local pl; pl=$(lib_src proxy-libintl)
    rm -rf "$src/subprojects/proxy-libintl"
    cp -a "$pl" "$src/subprojects/proxy-libintl"
    rm -rf "$src/subprojects/proxy-libintl/.git"
    # Подложенное не должно считаться правкой рабочей копии (patches.sh status).
    grep -qx '/subprojects/proxy-libintl/' "$src/.git/info/exclude" \
        || echo '/subprojects/proxy-libintl/' >> "$src/.git/info/exclude"

    meson_build glib \
        -Dtests=false -Dnls=disabled -Dlibmount=disabled -Dselinux=disabled \
        -Dxattr=false -Dglib_assert=false -Dglib_checks=false \
        -Dman=false -Dgtk_doc=false

    # В описаниях pkg-config записаны пути к утилитам glib (glib-mkenums,
    # glib-genmarshal…). Это сборки под OpenHarmony, а запускаться должны
    # утилиты машины сборки. Оставляем одни имена — тогда они ищутся по PATH.
    # Абсолютный путь не годится: pkg-config припишет к нему stage/root.
    sed -i 's|\${bindir}/||g' \
        "$SYSDIR/lib64/pkgconfig/glib-2.0.pc" \
        "$SYSDIR/lib64/pkgconfig/gio-2.0.pc" \
        "$SYSDIR/lib64/pkgconfig/gobject-2.0.pc"
}

group_base() { b_zlib_pc; b_libffi; b_pcre2; b_glib; }

# ==============================================================================
#  graphics: libxkbcommon, libepoxy, libpng, libjpeg-turbo, libwebp
# ==============================================================================

b_libxkbcommon() {
    # Разбор раскладок клавиатуры для WPEPlatform. X11, Wayland, реестр
    # раскладок и утилиты не нужны.
    meson_build libxkbcommon \
        -Denable-x11=false -Denable-wayland=false -Denable-xkbregistry=false \
        -Denable-docs=false -Denable-tools=false
}

b_libepoxy() {
    # Позднее связывание с EGL/GLES: функции ищутся в libEGL.so.1 и
    # libGLESv2.so.2 во время работы. GLX и X11 не нужны.
    meson_build libepoxy -Dglx=no -Dx11=false -Degl=yes -Dtests=false
}

b_libpng() {
    # zlib не собираем: libz.so есть в пакете разработчика (на стенде —
    # libshared_libz.z.so, см. заметки этапа 4 в README).
    autotools libpng --disable-shared --enable-static
}

b_libjpeg_turbo() {
    cmake_build libjpeg-turbo -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DWITH_TURBOJPEG=OFF
}

b_libwebp() {
    autotools libwebp --disable-shared --enable-static \
        --enable-libwebpdemux --enable-libwebpmux \
        --disable-gl --disable-sdl --disable-png --disable-jpeg --disable-tiff --disable-gif
}

group_graphics() { b_libxkbcommon; b_libepoxy; b_libpng; b_libjpeg_turbo; b_libwebp; }

# ==============================================================================
#  Разбор доводов
# ==============================================================================

DEP_GROUPS="base graphics"

run_target() {
    local t=$1
    if [[ " $DEP_GROUPS " == *" $t "* ]]; then
        say "группа $t"; "group_$t"
    elif declare -F "b_${t//-/_}" >/dev/null; then
        "b_${t//-/_}"
    else
        die "нет группы или библиотеки «$t» (группы: $DEP_GROUPS)"
    fi
}

if [ $# -eq 0 ]; then set -- $DEP_GROUPS; fi
for t in "$@"; do run_target "$t"; done

say "готово: stage/root/system"
